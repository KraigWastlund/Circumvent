import Observation
import SwiftUI

/// 2048 Sprint: everyone in a chat plays the same game of 2048, with the same new tiles in the same
/// order, and has 3 minutes for it. `SprintGame` has the rules.
enum Sprint2048 {
    static let title = "2048 Sprint"
    static let minutes = 3
}

// MARK: - What the server sends

/// What someone gets for their moves. Asking again gives the same.
struct SprintResult: Decodable, Equatable, Sendable {
    var score: Int
    var scores: [String: Int]
    /// The highest tile of everyone who has played.
    var topTiles: [String: Int]
    var finished: Bool
}

/// The reply to Play: what the whole game follows from, or the result for someone who has played.
enum SprintEntry: Decodable, Equatable, Sendable {
    /// The time runs on while the app is closed, so it can be less than the 3 minutes, or 0.
    case start(seed: UInt32, msLeft: Double)
    case result(SprintResult)

    private enum CodingKeys: String, CodingKey { case seed, msLeft, result }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let result = try container.decodeIfPresent(SprintResult.self, forKey: .result) {
            self = .result(result)
        } else {
            self = .start(
                seed: try container.decode(UInt32.self, forKey: .seed),
                msLeft: try container.decode(Double.self, forKey: .msLeft)
            )
        }
    }
}

/// `chats/{chatId}/games/{gameId}/results/current`, once this person may read it.
struct SprintResults: Equatable, Sendable {
    var scores: [String: Int]
    var topTiles: [String: Int]
}

extension SprintResults {
    init?(data: [String: Any]) {
        guard let scores = data["scores"] as? [String: Int],
              let topTiles = data["topTiles"] as? [String: Int] else { return nil }
        self.init(scores: scores, topTiles: topTiles)
    }
}

// MARK: - Wording

enum SprintText {
    /// "Logan won 2048 Sprint with 4,520 points", as in the notification; see `sprintResultText` in
    /// `sprint2048.ts`.
    static func winner(names: [String], score: Int) -> String {
        guard names.count > 1, let last = names.last else {
            return "\(names.first ?? "Someone") won 2048 Sprint with \(GemBlitzText.points(score))"
        }
        return "\(names.dropLast().joined(separator: ", ")) and \(last) tied at 2048 Sprint with \(GemBlitzText.points(score))"
    }

    /// Every player's score, highest first, with the highest tile they reached.
    static func scores(playedIds: [String], results: SprintResults, name: (String) -> String?) -> [PlayerScore] {
        GemBlitzText.scores(playedIds: playedIds, scores: results.scores, name: name).map {
            var player = $0
            if let tile = results.topTiles[player.id] {
                player.topTile = tile
                player.spoken += ", highest tile \(tile)"
            }
            return player
        }
    }

    static func winnerText(_ scores: [PlayerScore]) -> String? {
        let winners = scores.filter(\.isWinner)
        return winners.first.map { winner(names: winners.map(\.name), score: $0.score) }
    }

    /// The board for VoiceOver: "Row 1: 2, empty, 4, 8. Row 2: …".
    static func spoken(_ board: [Int]) -> String {
        stride(from: 0, to: board.count, by: SprintGame.size).map { start in
            let tiles = board[start..<min(start + SprintGame.size, board.count)]
            return "Row \(start / SprintGame.size + 1): \(tiles.map { $0 == 0 ? "empty" : "\($0)" }.joined(separator: ", "))."
        }.joined(separator: " ")
    }
}

// MARK: - Playing

/// A tile on the screen, which keeps its identity while it slides.
struct SprintTile: Identifiable, Equatable {
    let id: Int
    var value: Int
    var cell: Int
    /// Slides into another tile, and is taken out once it is there.
    var isAbsorbed = false
    /// Goes up with every tile that merged into this one, for the pop.
    var merges = 0
}

/// Joining and sending moves. `GameRepository` in the app.
protocol SprintPlaying: Sendable {
    /// Both throw a `GameFailure`.
    func joinSprint(chatId: String, gameId: String) async throws -> SprintEntry
    func submitSprint(chatId: String, gameId: String, moves: [Int], score: Int) async throws -> SprintResult
}

/// One person's way through a game. As in `WordHuntPlay`, the time doesn't stop when the screen
/// closes, so neither does this: the moves are sent when it is up, unless iOS ended the app before
/// that. Then opening the game again sends them.
@MainActor
@Observable
final class Sprint2048Play {
    /// `stuck` still shows the board for a moment when no move is left.
    enum Phase: Equatable { case ready, joining, playing, stuck, sending, results }

    /// Goes up with every move, for the haptics.
    struct Pulse: Equatable {
        var count = 0
        /// The highest tile that came from two; 0 when none did.
        var merged = 0
    }

    /// Short, so the board keeps up with fast swipes.
    static let slideSeconds = 0.1
    /// To see the full board.
    private static let lastLookSeconds = 1.5

    /// The games whose time runs or whose moves are being sent, so opening one again goes on with it
    /// instead of sending the moves a second time.
    private static var running: [String: Sprint2048Play] = [:]

    /// The game that still runs, or a new one.
    static func open(
        chatId: String, gameId: String, server: SprintPlaying, saved: GemMoveStore, today: TodaysGame? = nil
    ) -> Sprint2048Play {
        running[saved.id] ?? Sprint2048Play(chatId: chatId, gameId: gameId, server: server, saved: saved, today: today)
    }

    let chatId: String
    let gameId: String
    let today: TodaysGame?

    private(set) var phase = Phase.ready
    /// This person's own result, once the server has sent it.
    private(set) var own: SprintResult?
    /// Shown above the results.
    private(set) var notice: String?
    /// Why Play or sending didn't work.
    private(set) var errorText: String?
    private(set) var isDeleted = false

    private(set) var tiles: [SprintTile] = []
    private(set) var score = 0
    private(set) var secondsLeft = Sprint2048.minutes * 60
    private(set) var pulse = Pulse()

    /// Always ahead of what the board shows.
    @ObservationIgnored private(set) var game: SprintGame?
    /// The move whose tiles are still sliding.
    @ObservationIgnored private var sliding: SprintGame.Turn?
    /// This clock goes on while the phone sleeps.
    @ObservationIgnored private var end = ContinuousClock.now
    @ObservationIgnored private var nextId = 0
    @ObservationIgnored private let server: SprintPlaying
    @ObservationIgnored private let saved: GemMoveStore
    @ObservationIgnored private var cancelCard: (() -> Void)?
    @ObservationIgnored private var isLoadingOwnResult = false

    init(chatId: String, gameId: String, server: SprintPlaying, saved: GemMoveStore, today: TodaysGame? = nil) {
        self.chatId = chatId
        self.gameId = gameId
        self.server = server
        self.saved = saved
        self.today = today
    }

    // MARK: Card

    /// As in `GamePlay`: the thread stops listening while another chat is on top of it.
    func followCard(_ listen: (@escaping (Message?) -> Void) -> () -> Void) {
        guard cancelCard == nil else { return }
        cancelCard = listen { [weak self] card in
            guard card?.isDeleted == true else { return }
            MainActor.assumeIsolated { self?.deleted() }
        }
    }

    func stopFollowingCard() {
        cancelCard?()
        cancelCard = nil
    }

    // MARK: Server

    /// Takes a place, which starts the time, or goes on with the game. Looking at a game doesn't do this.
    func play() {
        guard phase == .ready, !isDeleted else { return }
        phase = .joining
        errorText = nil
        Self.running[saved.id] = self
        Task {
            do {
                switch try await server.joinSprint(chatId: chatId, gameId: gameId) {
                case .result(let result): finished(result)
                case .start(let seed, let msLeft): await run(seed: seed, msLeft: msLeft)
                }
            } catch {
                failed(error)
            }
        }
    }

    /// Gets the score of someone who played before, for when the results can't be read yet.
    func loadOwnResult() {
        guard phase == .ready, !isLoadingOwnResult else { return }
        isLoadingOwnResult = true
        Task {
            defer { isLoadingOwnResult = false }
            do {
                let entry = try await server.joinSprint(chatId: chatId, gameId: gameId)
                if case .result(let result) = entry, phase == .ready { finished(result) }
            } catch {
                if error as? GameFailure == .refused(.deleted) { deleted() }
            }
        }
    }

    func retrySending() {
        guard phase == .sending, errorText != nil else { return }
        Self.running[saved.id] = self
        send()
    }

    /// From the start, with the moves that were made before.
    private func run(seed: UInt32, msLeft: Double) async {
        guard !isDeleted else { return }
        end = .now + .milliseconds(msLeft)
        let game = SprintGame(seed: seed, moves: saved.moves)
        self.game = game
        score = game.score
        guard msLeft > 0, !game.isOver else { return send() }
        tiles = game.board.indices.filter { game.board[$0] > 0 }.map { newTile(game.board[$0], cell: $0) }
        phase = .playing
        while phase == .playing, !isDeleted {
            let left = ContinuousClock.now.duration(to: end) / .seconds(1)
            guard left > 0 else { return send() }
            secondsLeft = Int(left.rounded(.up))
            // Until the next second begins.
            try? await Task.sleep(until: end - .seconds(secondsLeft - 1), clock: .continuous)
        }
    }

    private func send() {
        guard let game else { return }
        phase = .sending
        errorText = nil
        Task {
            do {
                finished(try await server.submitSprint(
                    chatId: chatId, gameId: gameId, moves: game.moves.map(\.rawValue), score: game.score
                ))
            } catch {
                failed(error)
            }
        }
    }

    private func finished(_ result: SprintResult) {
        own = result
        errorText = nil
        phase = .results
        stop(keepingMoves: false)
    }

    private func failed(_ error: Error) {
        let failure = error as? GameFailure ?? .unknown
        switch failure {
        case .refused(.deleted):
            deleted()
        case .refused(.ended):
            notice = phase == .sending
                ? "This game ended before your score was sent, so you're not in the scores." : failure.message
            errorText = nil
            phase = .results
            stop(keepingMoves: false)
        default:
            if phase == .joining { phase = .ready }
            errorText = failure.message
            // Opening the game again asks the server how it stands, and sends the kept moves.
            stop(keepingMoves: true)
        }
    }

    private func deleted() {
        isDeleted = true
        stop(keepingMoves: false)
    }

    private func stop(keepingMoves: Bool) {
        if Self.running[saved.id] === self { Self.running[saved.id] = nil }
        if !keepingMoves { saved.clear() }
    }

    // MARK: Board

    func slide(_ move: SprintMove) {
        // The timer can be a little late, for one after the phone slept.
        guard phase == .playing, !isDeleted, ContinuousClock.now < end, let turn = game?.play(move), let game else { return }
        // Before anything moves, so closing the app now can't take the move back.
        saved.save(game.moves.map(\.rawValue))
        // A fast swipe: the tiles of the last one are taken to be there.
        settle()
        sliding = turn
        score = game.score
        let count = pulse.count + 1
        pulse = Pulse(count: count, merged: turn.merged.map { game.board[$0] }.max() ?? 0)
        let targets = Dictionary(uniqueKeysWithValues: turn.slides.map { ($0.from, $0.to) })
        var taken: Set<Int> = []
        withAnimation(.easeOut(duration: Self.slideSeconds)) {
            for index in tiles.indices {
                guard let target = targets[tiles[index].cell] else { continue }
                tiles[index].cell = target
                // Two go to the same place, and only one of them stays.
                tiles[index].isAbsorbed = !taken.insert(target).inserted
            }
        }
        AccessibilityNotification.Announcement(SprintText.spoken(game.board)).post()
        Task {
            try? await Task.sleep(for: .seconds(Self.slideSeconds))
            if pulse.count == count { settle() }
        }
        if game.isOver {
            phase = .stuck
            Task {
                try? await Task.sleep(for: .seconds(Self.lastLookSeconds))
                if !isDeleted { send() }
            }
        }
    }

    /// The tiles have arrived: merges two into one, and adds the new tile.
    private func settle() {
        guard let turn = sliding else { return }
        sliding = nil
        tiles.removeAll(where: \.isAbsorbed)
        for index in tiles.indices where turn.merged.contains(tiles[index].cell) {
            tiles[index].value *= 2
            tiles[index].merges += 1
        }
        tiles.append(newTile(turn.addedValue, cell: turn.added))
    }

    private func newTile(_ value: Int, cell: Int) -> SprintTile {
        nextId += 1
        return SprintTile(id: nextId, value: value, cell: cell)
    }
}

// MARK: - The screen

/// What the screen of 2048 Sprint shows, as plain values. The board comes from `Sprint2048Play`.
enum Sprint2048Content: Equatable {
    typealias Ready = WordHuntContent.Ready
    typealias Results = GemBlitzContent.Results

    case loading
    case ready(Ready)
    case playing
    case sending
    case sendFailed(String)
    case results(Results)
    case message(String)

    @MainActor
    init(play: Sprint2048Play, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if play.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        switch play.phase {
        case .playing, .stuck:
            self = .playing
        case .sending:
            self = play.errorText.map(Self.sendFailed) ?? .sending
        case .results:
            self = Self.results(play: play, followed: followed, uid: uid, name: name)
        case .ready, .joining:
            guard let followed, let game = followed.game else {
                self = followed?.isUnavailable == true ? .message("This game can't be opened right now.") : .loading
                return
            }
            if followed.canReadResults(uid) {
                self = Self.results(play: play, followed: followed, uid: uid, name: name)
            } else {
                self = .ready(Ready(
                    notice: play.today?.message(for: Sprint2048.title),
                    played: WordGuessText.played(game.playedIds.count),
                    canPlay: game.hasPlace(for: uid),
                    action: game.playerIds.contains(uid) ? GameCardState.goOn : GameCardState.play,
                    isJoining: play.phase == .joining,
                    errorText: play.errorText
                ))
            }
        }
    }

    /// From this person's own result, the stored results, or both. The stored ones have the
    /// newest scores.
    @MainActor
    private static func results(
        play: Sprint2048Play, followed: FollowedGame?, uid: String, name: (String) -> String?
    ) -> Sprint2048Content {
        guard let all = followed?.results?.sprint2048
            ?? play.own.map({ SprintResults(scores: $0.scores, topTiles: $0.topTiles) }) else {
            let isRefused = followed?.isUnavailable == true || followed?.areResultsUnavailable == true
            return isRefused ? .message("The results can't be opened right now.") : .loading
        }
        let playedIds = followed?.game?.playedIds ?? []
        var scores = SprintText.scores(
            // Right after sending, the reply can know of someone the game doesn't list here yet.
            playedIds: playedIds + all.scores.keys.filter { !playedIds.contains($0) }.sorted(),
            results: all, name: name
        )
        let isFinished = followed?.game?.isFinished == true || play.own?.finished == true
        let status = isFinished
            ? SprintText.winnerText(scores) ?? TriviaText.nobodyPlayed
            : "\(WordGuessText.played(scores.count)). The winner shows here when the game ends."
        // Nobody has won yet while others can still play.
        if !isFinished { for index in scores.indices { scores[index].isWinner = false } }
        return .results(Results(
            // Not after playing it just now.
            notice: play.notice ?? (play.today == .played ? play.today?.message(for: Sprint2048.title, canPlayAgain: true) : nil),
            own: (play.own?.score ?? all.scores[uid]).map { "You scored \(GemBlitzText.points($0))" },
            status: status,
            scores: scores
        ))
    }
}
