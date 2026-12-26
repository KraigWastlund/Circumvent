import Observation
import SwiftUI

/// Gem Blitz: everyone in a chat gets the same board of gems and 20 moves. `GemGame` has the rules.
enum GemBlitz {
    static let title = "Gem Blitz"
}

// MARK: - What the server sends

/// What someone gets for their moves. Asking again gives the same score.
struct GemBlitzResult: Decodable, Equatable, Sendable {
    var score: Int
    var scores: [String: Int]
    var finished: Bool
}

/// The reply to Play: what the whole game follows from, or the result for someone who has played.
enum GemBlitzEntry: Decodable, Equatable, Sendable {
    case seed(UInt32)
    case result(GemBlitzResult)

    private enum CodingKeys: String, CodingKey { case seed, result }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let result = try container.decodeIfPresent(GemBlitzResult.self, forKey: .result) {
            self = .result(result)
        } else {
            self = .seed(try container.decode(UInt32.self, forKey: .seed))
        }
    }
}

/// `chats/{chatId}/games/{gameId}/results/current`, once this person may read it.
struct GemBlitzResults: Equatable, Sendable {
    var scores: [String: Int]
}

extension GemBlitzResults {
    init?(data: [String: Any]) {
        guard data["seed"] is Int, let scores = data["scores"] as? [String: Int] else { return nil }
        self.init(scores: scores)
    }
}

// MARK: - Wording

enum GemBlitzText {
    static func number(_ value: Int) -> String { value.formatted(.number.locale(Locale(identifier: "en_US"))) }
    static func points(_ score: Int) -> String { "\(number(score)) points" }
    static func movesLeft(_ count: Int) -> String { count == 1 ? "1 move left" : "\(count) moves left" }

    /// "Logan won Gem Blitz with 4,520 points", as in the notification; see `gemResultText` in
    /// `gemBlitz.ts`.
    static func winner(names: [String], score: Int) -> String {
        guard names.count > 1, let last = names.last else {
            return "\(names.first ?? "Someone") won Gem Blitz with \(points(score))"
        }
        return "\(names.dropLast().joined(separator: ", ")) and \(last) tied at Gem Blitz with \(points(score))"
    }

    /// Every player's score, highest first.
    static func scores(playedIds: [String], scores: [String: Int], name: (String) -> String?) -> [PlayerScore] {
        TriviaText.scores(playedIds: playedIds, scores: scores, name: name).map {
            var player = $0
            player.text = number($0.score)
            player.spoken = points($0.score)
            return player
        }
    }

    static func winnerText(_ scores: [PlayerScore]) -> String? {
        let winners = scores.filter(\.isWinner)
        return winners.first.map { winner(names: winners.map(\.name), score: $0.score) }
    }
}

// MARK: - Playing

/// Keeps the moves of games that aren't sent yet on this phone. Leaving in the middle would
/// otherwise be a way to try the same board again. 2048 Sprint keeps its own under another key.
struct GemMoveStore {
    private struct Entry: Codable {
        var moves: [Int]
        var savedAt: Date
    }

    static let sprintKey = "sprint2048Moves"
    /// Longer than any game stays open.
    private static let lifetime: TimeInterval = 3 * 24 * 60 * 60

    var defaults = UserDefaults.standard
    var key = "gemBlitzMoves"
    let uid: String
    let gameId: String

    var id: String { "\(uid)/\(gameId)" }

    private func entries() -> [String: Entry] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    private func store(_ entries: [String: Entry], now: Date) {
        let recent = entries.filter { now.timeIntervalSince($0.value.savedAt) < Self.lifetime }
        defaults.set(try? JSONEncoder().encode(recent), forKey: key)
    }

    var moves: [Int] { entries()[id]?.moves ?? [] }

    func save(_ moves: [Int], now: Date = Date()) {
        var all = entries()
        all[id] = Entry(moves: moves, savedAt: now)
        store(all, now: now)
    }

    func clear(now: Date = Date()) {
        var all = entries()
        guard all.removeValue(forKey: id) != nil else { return }
        store(all, now: now)
    }
}

/// A gem on the screen, which keeps its identity while it moves.
struct GemTile: Identifiable, Equatable {
    let id: Int
    var gem: Gem
    var cell: Int
    /// Shrinks away; it is taken out once the others fall.
    var isCleared = false
    /// How many rows it came down when it was new.
    var fallRows = 0
}

/// Points that float up from where gems were cleared.
struct GemPopup: Identifiable, Equatable {
    let id: Int
    var points: Int
    var cascade: Int
    /// In cells, from the top left of the board.
    var row: Double
    var column: Double
}

/// Joining and sending moves. `GameRepository` in the app.
protocol GemBlitzPlaying: Sendable {
    /// Both throw a `GameFailure`.
    func joinGemBlitz(chatId: String, gameId: String) async throws -> GemBlitzEntry
    func submitGemBlitz(chatId: String, gameId: String, moves: [Int], score: Int) async throws -> GemBlitzResult
}

/// One person's way through a game while its screen is open, with everything that moves on the
/// board. The game itself is always ahead of what the board shows.
@MainActor
@Observable
final class GemBlitzPlay {
    enum Phase: Equatable { case ready, joining, playing, sending, results }

    /// Goes up with every round of clearing, for the haptics.
    struct Pulse: Equatable {
        var count = 0
        var cascade = 0
    }

    let chatId: String
    let gameId: String
    let today: TodaysGame?

    private(set) var phase = Phase.ready
    /// This person's own result, once the server has sent it.
    private(set) var own: GemBlitzResult?
    /// Shown above the results.
    private(set) var notice: String?
    /// Why Play or sending didn't work.
    private(set) var errorText: String?
    private(set) var isDeleted = false

    private(set) var tiles: [GemTile] = []
    private(set) var popups: [GemPopup] = []
    private(set) var selected: Int?
    /// The score so far, counting up as gems are cleared.
    private(set) var score = 0
    private(set) var movesLeft = GemGame.movesPerGame
    /// 2 and up while gems that fell clear by themselves.
    private(set) var cascade = 0
    private(set) var isReshuffling = false
    private(set) var pulse = Pulse()
    /// Goes up with every swap that does nothing.
    private(set) var refusals = 0
    private(set) var isMoving = false

    @ObservationIgnored private(set) var game: GemGame?
    @ObservationIgnored private let server: GemBlitzPlaying
    @ObservationIgnored private let saved: GemMoveStore
    /// 1 in the app; 0 makes the tests wait for nothing.
    @ObservationIgnored private let pace: Double
    @ObservationIgnored private var nextId = 0
    @ObservationIgnored private var cancelCard: (() -> Void)?
    @ObservationIgnored private var isLoadingOwnResult = false

    init(
        chatId: String, gameId: String, server: GemBlitzPlaying, saved: GemMoveStore,
        today: TodaysGame? = nil, pace: Double = 1
    ) {
        self.chatId = chatId
        self.gameId = gameId
        self.server = server
        self.saved = saved
        self.today = today
        self.pace = pace
    }

    // MARK: Card

    /// As in `GamePlay`: the thread stops listening while another chat is on top of it.
    func followCard(_ listen: (@escaping (Message?) -> Void) -> () -> Void) {
        guard cancelCard == nil else { return }
        cancelCard = listen { [weak self] card in
            guard card?.isDeleted == true else { return }
            MainActor.assumeIsolated { self?.isDeleted = true }
        }
    }

    func stopFollowingCard() {
        cancelCard?()
        cancelCard = nil
    }

    // MARK: Server

    /// Takes a place, or goes on with a game that was left. Looking at a game doesn't do this.
    func play() {
        guard phase == .ready else { return }
        phase = .joining
        errorText = nil
        Task {
            do {
                entered(try await server.joinGemBlitz(chatId: chatId, gameId: gameId))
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
                let entry = try await server.joinGemBlitz(chatId: chatId, gameId: gameId)
                if case .result = entry, phase == .ready { entered(entry) }
            } catch {
                if error as? GameFailure == .refused(.deleted) { isDeleted = true }
            }
        }
    }

    func retrySending() {
        guard phase == .sending, errorText != nil else { return }
        send()
    }

    private func entered(_ entry: GemBlitzEntry) {
        switch entry {
        case .result(let result):
            finished(result)
        case .seed(let seed):
            let game = GemGame(seed: seed, moves: saved.moves) ?? GemGame(seed: seed)
            self.game = game
            score = game.score
            movesLeft = game.movesLeft
            guard movesLeft > 0 else {
                // Left while the last move was still falling, or it couldn't be sent.
                send()
                return
            }
            tiles = newTiles(game.board, fallRows: 0)
            phase = .playing
        }
    }

    private func send() {
        guard let game else { return }
        phase = .sending
        errorText = nil
        Task {
            do {
                finished(try await server.submitGemBlitz(
                    chatId: chatId, gameId: gameId, moves: game.moves, score: game.score
                ))
            } catch {
                failed(error)
            }
        }
    }

    private func finished(_ result: GemBlitzResult) {
        own = result
        errorText = nil
        phase = .results
        saved.clear()
    }

    private func failed(_ error: Error) {
        let failure = error as? GameFailure ?? .unknown
        switch failure {
        case .refused(.deleted):
            isDeleted = true
            saved.clear()
        case .refused(.ended):
            notice = phase == .sending ? "This game has ended, so your score wasn't counted." : failure.message
            errorText = nil
            phase = .results
            saved.clear()
        default:
            if phase == .joining { phase = .ready }
            errorText = failure.message
        }
    }

    // MARK: Board

    private var canMove: Bool { phase == .playing && !isMoving && movesLeft > 0 && !isDeleted }

    /// The first tap picks a gem, and one on a neighbor swaps them. Elsewhere it picks another one.
    func tap(_ cell: Int) {
        guard canMove else { return }
        guard let first = selected, first != cell else {
            selected = selected == cell ? nil : cell
            return
        }
        guard let move = GemGame.move(from: first, to: cell) else {
            selected = cell
            return
        }
        make(move)
    }

    /// Swaps a gem with the one next to it in the direction of the swipe.
    func swipe(_ cell: Int, rows: Int, columns: Int) {
        let (row, column) = (GemGame.row(cell) + rows, GemGame.column(cell) + columns)
        guard canMove, (0..<GemGame.size).contains(row), (0..<GemGame.size).contains(column),
              let move = GemGame.move(from: cell, to: row * GemGame.size + column) else { return }
        make(move)
    }

    private func make(_ move: Int) {
        guard var game, let cells = GemGame.cells(of: move) else { return }
        selected = nil
        isMoving = true
        guard let turn = game.play(move) else {
            Task {
                swapTiles(cells)
                await wait(0.17)
                refusals += 1
                swapTiles(cells)
                await wait(0.17)
                isMoving = false
            }
            return
        }
        self.game = game
        // Before anything moves, so closing the screen now can't take the move back.
        saved.save(game.moves)
        Task { await show(turn, of: cells, game: game) }
    }

    private func show(_ turn: GemGame.Turn, of cells: (first: Int, second: Int), game: GemGame) async {
        movesLeft = game.movesLeft
        swapTiles(cells)
        await wait(0.17)
        for (index, step) in turn.steps.enumerated() {
            clear(step, cascade: index + 1)
            await wait(0.24)
            drop(step)
            await wait(0.36)
        }
        withAnimation(.easeOut(duration: 0.2)) { cascade = 0 }
        AccessibilityNotification.Announcement(
            "\(GemBlitzText.points(turn.steps.map(\.points).reduce(0, +))). \(GemBlitzText.movesLeft(movesLeft))"
        ).post()
        if turn.wasReshuffled, movesLeft > 0 { await reshuffle(game.board) }
        guard movesLeft == 0 else {
            isMoving = false
            return
        }
        // Time to see the last score.
        await wait(0.8)
        popups = []
        isMoving = false
        if !isDeleted { send() }
    }

    private func swapTiles(_ cells: (first: Int, second: Int)) {
        withAnimation(.easeInOut(duration: 0.16)) {
            for index in tiles.indices {
                if tiles[index].cell == cells.first {
                    tiles[index].cell = cells.second
                } else if tiles[index].cell == cells.second {
                    tiles[index].cell = cells.first
                }
            }
        }
    }

    private func clear(_ step: GemGame.Step, cascade: Int) {
        let cleared = Set(step.cleared)
        nextId += 1
        let count = Double(cleared.count)
        let popup = GemPopup(
            id: nextId, points: step.points, cascade: cascade,
            row: step.cleared.map { Double(GemGame.row($0)) }.reduce(0, +) / count + 0.5,
            column: step.cleared.map { Double(GemGame.column($0)) }.reduce(0, +) / count + 0.5
        )
        // The ones before are no longer visible.
        popups = popups.suffix(2) + [popup]
        pulse = Pulse(count: pulse.count + 1, cascade: cascade)
        withAnimation(.easeOut(duration: 0.22)) {
            score += step.points
            self.cascade = cascade
            for index in tiles.indices {
                if let special = step.specials[tiles[index].cell] {
                    tiles[index].gem = special
                } else if cleared.contains(tiles[index].cell) {
                    tiles[index].isCleared = true
                }
            }
        }
    }

    private func drop(_ step: GemGame.Step) {
        tiles.removeAll(where: \.isCleared)
        let targets = Dictionary(uniqueKeysWithValues: step.drops.compactMap { drop in drop.from.map { ($0, drop.to) } })
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            for index in tiles.indices {
                if let target = targets[tiles[index].cell] { tiles[index].cell = target }
            }
            tiles += step.drops.filter { $0.from == nil }.map { newTile($0.gem, cell: $0.to, fallRows: $0.rows) }
        }
    }

    private func reshuffle(_ board: [Gem]) async {
        withAnimation(.easeIn(duration: 0.25)) {
            isReshuffling = true
            for index in tiles.indices { tiles[index].isCleared = true }
        }
        await wait(0.9)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            tiles = newTiles(board, fallRows: GemGame.size)
            isReshuffling = false
        }
        await wait(0.45)
    }

    private func newTiles(_ board: [Gem], fallRows: Int) -> [GemTile] {
        board.enumerated().map { newTile($1, cell: $0, fallRows: fallRows) }
    }

    private func newTile(_ gem: Gem, cell: Int, fallRows: Int) -> GemTile {
        nextId += 1
        return GemTile(id: nextId, gem: gem, cell: cell, fallRows: fallRows)
    }

    private func wait(_ seconds: Double) async {
        if pace > 0 { try? await Task.sleep(for: .seconds(seconds * pace)) }
    }
}

// MARK: - The screen

/// What the screen of Gem Blitz shows, as plain values. The board comes from `GemBlitzPlay`.
enum GemBlitzContent: Equatable {
    struct Ready: Equatable {
        /// Why this game opened instead of a new one.
        var notice: String?
        var played: String
        var canPlay: Bool
        var isJoining = false
        var errorText: String?
    }

    struct Results: Equatable {
        var notice: String?
        /// "You scored 4,520 points"; nil when this person didn't finish.
        var own: String?
        /// Who won, or how many have finished so far.
        var status: String
        var scores: [PlayerScore]
    }

    case loading
    case ready(Ready)
    case playing
    case sending
    case sendFailed(String)
    case results(Results)
    case message(String)

    @MainActor
    init(play: GemBlitzPlay, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if play.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        switch play.phase {
        case .playing:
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
                    notice: play.today?.message(for: GemBlitz.title),
                    played: WordGuessText.played(game.playedIds.count),
                    canPlay: game.hasPlace(for: uid),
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
        play: GemBlitzPlay, followed: FollowedGame?, uid: String, name: (String) -> String?
    ) -> GemBlitzContent {
        guard let allScores = followed?.results?.gemBlitz?.scores ?? play.own?.scores else {
            let isRefused = followed?.isUnavailable == true || followed?.areResultsUnavailable == true
            return isRefused ? .message("The results can't be opened right now.") : .loading
        }
        let playedIds = followed?.game?.playedIds ?? []
        var scores = GemBlitzText.scores(
            // Right after sending, the reply can know of someone the game doesn't list here yet.
            playedIds: playedIds + allScores.keys.filter { !playedIds.contains($0) }.sorted(),
            scores: allScores, name: name
        )
        let isFinished = followed?.game?.isFinished == true || play.own?.finished == true
        let status = isFinished
            ? GemBlitzText.winnerText(scores) ?? TriviaText.nobodyPlayed
            : "\(WordGuessText.played(scores.count)). The winner shows here when the game ends."
        // Nobody has won yet while others can still play.
        if !isFinished { for index in scores.indices { scores[index].isWinner = false } }
        return .results(Results(
            // Not after playing it just now.
            notice: play.notice ?? (play.today == .played ? play.today?.message(for: GemBlitz.title, canPlayAgain: true) : nil),
            own: (play.own?.score ?? allScores[uid]).map { "You scored \(GemBlitzText.points($0))" },
            status: status,
            scores: scores
        ))
    }
}
