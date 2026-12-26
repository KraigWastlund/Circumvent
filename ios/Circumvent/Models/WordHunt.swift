import Observation
import SwiftUI

/// Word Hunt: everyone in a chat gets the same 4 by 4 letters and 90 seconds to find words in them.
/// Keep the rules the same as `firebase/functions/src/wordHunt.ts`, which looks up every word again.
enum WordHunt {
    static let title = "Word Rush"
    static let gridSize = 4
    static let tileCount = gridSize * gridSize
    static let seconds = 90
    static let minWordLength = 3
    /// For words of 3, 4, 5, 6 and 7 letters, and for all longer ones.
    private static let points = [100, 400, 800, 1400, 1800, 2200]

    static func points(for word: String) -> Int {
        word.count < minWordLength ? 0 : points[min(word.count - minWordLength, points.count - 1)]
    }

    static func score(of words: [String]) -> Int { words.reduce(0) { $0 + points(for: $1) } }

    /// `firebase/functions/words/wordHunt.txt`, the server's own list: a word on each line.
    static func dictionary() -> Data {
        Bundle.main.url(forResource: "wordHunt", withExtension: "txt")
            .flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
    }
}

/// The 16 tiles, row by row from the top left: a lowercase letter each, or "qu".
struct HuntGrid: Equatable, Sendable {
    let tiles: [String]

    /// Nil when these aren't 16 tiles of lowercase letters.
    init?(tiles: [String]) {
        guard tiles.count == WordHunt.tileCount,
              tiles.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy((97...122).contains) }) else { return nil }
        self.tiles = tiles
    }

    static func row(_ tile: Int) -> Int { tile / WordHunt.gridSize }
    static func column(_ tile: Int) -> Int { tile % WordHunt.gridSize }

    /// Next to each other: across, down or diagonally.
    static func areNeighbors(_ tile: Int, _ other: Int) -> Bool {
        tile != other && abs(row(tile) - row(other)) <= 1 && abs(column(tile) - column(other)) <= 1
    }

    private static let neighbors = (0..<WordHunt.tileCount).map { tile in
        (0..<WordHunt.tileCount).filter { areNeighbors(tile, $0) }
    }

    func spell(_ path: [Int]) -> String { path.map { tiles[$0] }.joined() }

    /// The path after the finger gets to a tile. Going back to the tile before the last one takes
    /// the last one away.
    static func extended(_ path: [Int], to tile: Int) -> [Int] {
        guard let last = path.last else { return [tile] }
        if path.count > 1, tile == path[path.count - 2] { return path.dropLast() }
        return path.contains(tile) || !areNeighbors(last, tile) ? path : path + [tile]
    }

    /// Those of the dictionary's words that go from tile to neighboring tile, using none twice.
    func words(in dictionary: Data) -> Set<String> {
        let tiles = tiles.map { Array($0.utf8) }
        let missing = ~tiles.joined().reduce(UInt32(0)) { $0 | 1 << UInt32($1 - 97) }

        func goesOn(_ word: ArraySlice<UInt8>, _ tile: Int, _ used: Int) -> Bool {
            guard used & 1 << tile == 0, word.starts(with: tiles[tile]) else { return false }
            let rest = word.dropFirst(tiles[tile].count)
            return rest.isEmpty || Self.neighbors[tile].contains { goesOn(rest, $0, used | 1 << tile) }
        }

        var found: Set<String> = []
        dictionary.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var start = 0
            var letters: UInt32 = 0
            for index in 0...bytes.count {
                let byte = index < bytes.count ? bytes[index] : 10
                guard byte == 10 else {
                    // Anything but a letter counts as one no grid has.
                    letters |= 1 << ((97...122).contains(byte) ? UInt32(byte - 97) : 31)
                    continue
                }
                // Checking the letters first leaves out nearly all words at once.
                if index > start, letters & missing == 0 {
                    let word = Array(bytes[start..<index])
                    if tiles.indices.contains(where: { goesOn(word[...], $0, 0) }) {
                        found.insert(String(decoding: word, as: UTF8.self))
                    }
                }
                start = index + 1
                letters = 0
            }
        }
        return found
    }
}

// MARK: - What the server sends

/// What someone gets once their words are counted. Asking again gives the same.
struct WordHuntResult: Decodable, Equatable, Sendable {
    var score: Int
    /// Those that counted, in the order they were found.
    var words: [String]
    var scores: [String: Int]
    /// The longest word of everyone who found one.
    var bestWords: [String: String]
    var finished: Bool
}

/// The reply to Play: the letters, or the result for someone who has played.
enum WordHuntEntry: Decodable, Equatable, Sendable {
    /// The time runs on while the app is closed, so it can be less than the 90 seconds, or 0.
    case start(HuntGrid, msLeft: Double)
    case result(WordHuntResult)

    private enum CodingKeys: String, CodingKey { case grid, msLeft, result }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let result = try container.decodeIfPresent(WordHuntResult.self, forKey: .result) {
            self = .result(result)
            return
        }
        guard let grid = HuntGrid(tiles: try container.decode([String].self, forKey: .grid)) else {
            throw DecodingError.dataCorruptedError(forKey: .grid, in: container, debugDescription: "Not 16 tiles")
        }
        self = .start(grid, msLeft: try container.decode(Double.self, forKey: .msLeft))
    }
}

/// `chats/{chatId}/games/{gameId}/results/current`, once this person may read it.
struct WordHuntResults: Equatable, Sendable {
    var scores: [String: Int]
    var bestWords: [String: String]
}

extension WordHuntResults {
    init?(data: [String: Any]) {
        guard data["grid"] is [String], let scores = data["scores"] as? [String: Int],
              let bestWords = data["bestWords"] as? [String: String] else { return nil }
        self.init(scores: scores, bestWords: bestWords)
    }
}

// MARK: - Wording

enum WordHuntText {
    static func words(_ count: Int) -> String { count == 1 ? "1 word" : "\(count) words" }

    /// "1:05".
    static func time(_ seconds: Int) -> String { "\(seconds / 60):\(seconds % 60 < 10 ? "0" : "")\(seconds % 60)" }

    /// "TEQUILA +1,800".
    static func worth(_ word: String) -> String {
        "\(word.uppercased()) +\(GemBlitzText.number(WordHunt.points(for: word)))"
    }

    /// What became of the last word.
    static func attempt(_ attempt: HuntAttempt) -> String {
        switch attempt.verdict {
        case .found: return worth(attempt.word)
        case .repeated: return "\(attempt.word.uppercased()) — already found"
        case .tooShort: return "\(attempt.word.uppercased()) — too short"
        case .notAWord: return "\(attempt.word.uppercased()) — not a word"
        }
    }

    /// For VoiceOver, which would spell a word in capitals.
    static func spoken(_ attempt: HuntAttempt) -> String {
        switch attempt.verdict {
        case .found: return "\(attempt.word), \(GemBlitzText.points(WordHunt.points(for: attempt.word)))"
        case .repeated: return "\(attempt.word), already found"
        case .tooShort: return "\(attempt.word), too short"
        case .notAWord: return "\(attempt.word), not a word"
        }
    }

    /// "Logan won Word Rush with 4,200 points", as in the notification; see `huntResultText` in
    /// `wordHunt.ts`.
    static func winner(names: [String], score: Int) -> String {
        guard names.count > 1, let last = names.last else {
            return "\(names.first ?? "Someone") won Word Rush with \(GemBlitzText.points(score))"
        }
        return "\(names.dropLast().joined(separator: ", ")) and \(last) tied at Word Rush with \(GemBlitzText.points(score))"
    }

    /// Every player's score, highest first, with the longest word they found.
    static func scores(playedIds: [String], results: WordHuntResults, name: (String) -> String?) -> [PlayerScore] {
        GemBlitzText.scores(playedIds: playedIds, scores: results.scores, name: name).map {
            var player = $0
            if let word = results.bestWords[player.id] {
                player.detail = "Longest word: \(word.uppercased())"
                player.spoken += ", longest word \(word)"
            }
            return player
        }
    }

    static func winnerText(_ scores: [PlayerScore]) -> String? {
        let winners = scores.filter(\.isWinner)
        return winners.first.map { winner(names: winners.map(\.name), score: $0.score) }
    }
}

// MARK: - Playing

/// Keeps the words of games that aren't sent yet on this phone: the server only gets them once the
/// time is up.
struct HuntWordStore {
    private struct Entry: Codable {
        var words: [String]
        var savedAt: Date
    }

    private static let key = "wordHuntWords"
    /// Longer than any game stays open.
    private static let lifetime: TimeInterval = 3 * 24 * 60 * 60

    var defaults = UserDefaults.standard
    let uid: String
    let gameId: String

    var id: String { "\(uid)/\(gameId)" }

    private func entries() -> [String: Entry] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    private func store(_ entries: [String: Entry], now: Date) {
        let recent = entries.filter { now.timeIntervalSince($0.value.savedAt) < Self.lifetime }
        defaults.set(try? JSONEncoder().encode(recent), forKey: Self.key)
    }

    var words: [String] { entries()[id]?.words ?? [] }

    func save(_ words: [String], now: Date = Date()) {
        var all = entries()
        all[id] = Entry(words: words, savedAt: now)
        store(all, now: now)
    }

    func clear(now: Date = Date()) {
        var all = entries()
        guard all.removeValue(forKey: id) != nil else { return }
        store(all, now: now)
    }
}

/// What a row of tiles is worth.
enum HuntVerdict: Equatable { case found, repeated, tooShort, notAWord }

/// A word someone tried. The number tells two tries of the same word apart.
struct HuntAttempt: Equatable {
    var word: String
    var verdict: HuntVerdict
    var number: Int
}

/// Joining and sending words. `GameRepository` in the app.
protocol WordHuntPlaying: Sendable {
    /// Both throw a `GameFailure`.
    func joinWordHunt(chatId: String, gameId: String) async throws -> WordHuntEntry
    func submitWordHunt(chatId: String, gameId: String, words: [String], score: Int) async throws -> WordHuntResult
}

/// One person's way through a game. The words are judged on this phone. The time doesn't stop when
/// the screen closes, so neither does this: the words are sent when it is up, unless iOS ended the
/// app before that. Then opening the game again sends them.
@MainActor
@Observable
final class WordHuntPlay {
    enum Phase: Equatable { case ready, joining, hunting, sending, results }

    /// The games whose time runs or whose words are being sent, so opening one again goes on with it
    /// instead of sending the words a second time.
    private static var running: [String: WordHuntPlay] = [:]

    /// The game that still runs, or a new one.
    static func open(
        chatId: String, gameId: String, server: WordHuntPlaying, saved: HuntWordStore, today: TodaysGame? = nil
    ) -> WordHuntPlay {
        running[saved.id] ?? WordHuntPlay(chatId: chatId, gameId: gameId, server: server, saved: saved, today: today)
    }

    let chatId: String
    let gameId: String
    let today: TodaysGame?

    private(set) var phase = Phase.ready
    /// This person's own result, once the server has sent it.
    private(set) var own: WordHuntResult?
    /// Shown above the results.
    private(set) var notice: String?
    /// Why Play or sending didn't work.
    private(set) var errorText: String?
    private(set) var isDeleted = false

    private(set) var grid: HuntGrid?
    /// In the order they were found.
    private(set) var words: [String] = []
    private(set) var secondsLeft = WordHunt.seconds
    private(set) var attempt: HuntAttempt?

    /// Every word in the grid.
    @ObservationIgnored private var findable: Set<String> = []
    @ObservationIgnored private let server: WordHuntPlaying
    @ObservationIgnored private let saved: HuntWordStore
    @ObservationIgnored private var cancelCard: (() -> Void)?
    @ObservationIgnored private var isLoadingOwnResult = false

    init(chatId: String, gameId: String, server: WordHuntPlaying, saved: HuntWordStore, today: TodaysGame? = nil) {
        self.chatId = chatId
        self.gameId = gameId
        self.server = server
        self.saved = saved
        self.today = today
    }

    var score: Int { WordHunt.score(of: words) }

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
                switch try await server.joinWordHunt(chatId: chatId, gameId: gameId) {
                case .result(let result): finished(result)
                case .start(let grid, let msLeft): await hunt(in: grid, msLeft: msLeft)
                }
            } catch {
                failed(error)
            }
        }
    }

    /// Gets the words of someone who played before.
    func loadOwnResult() {
        guard phase == .ready, !isLoadingOwnResult else { return }
        isLoadingOwnResult = true
        Task {
            defer { isLoadingOwnResult = false }
            do {
                let entry = try await server.joinWordHunt(chatId: chatId, gameId: gameId)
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

    private func hunt(in grid: HuntGrid, msLeft: Double) async {
        let findable = await Task.detached(priority: .userInitiated) { grid.words(in: WordHunt.dictionary()) }.value
        // Only now, so a slow phone doesn't cost any time. This clock goes on while the phone sleeps.
        let end = ContinuousClock.now + .milliseconds(msLeft)
        self.grid = grid
        self.findable = findable
        words = saved.words.filter(findable.contains)
        while !isDeleted {
            let left = ContinuousClock.now.duration(to: end) / .seconds(1)
            guard left > 0 else { break }
            secondsLeft = Int(left.rounded(.up))
            phase = .hunting
            // Until the next second begins.
            try? await Task.sleep(until: end - .seconds(secondsLeft - 1), clock: .continuous)
        }
        if !isDeleted { send() }
    }

    private func send() {
        phase = .sending
        errorText = nil
        Task {
            do {
                finished(try await server.submitWordHunt(chatId: chatId, gameId: gameId, words: words, score: score))
            } catch {
                failed(error)
            }
        }
    }

    private func finished(_ result: WordHuntResult) {
        own = result
        errorText = nil
        phase = .results
        stop(keepingWords: false)
    }

    private func failed(_ error: Error) {
        let failure = error as? GameFailure ?? .unknown
        switch failure {
        case .refused(.deleted):
            deleted()
        case .refused(.ended):
            notice = phase == .sending
                ? "This game ended before your words were sent, so you're not in the scores." : failure.message
            errorText = nil
            phase = .results
            stop(keepingWords: false)
        default:
            if phase == .joining { phase = .ready }
            errorText = failure.message
            // Opening the game again asks the server how it stands, and sends the kept words.
            stop(keepingWords: true)
        }
    }

    private func deleted() {
        isDeleted = true
        stop(keepingWords: false)
    }

    private func stop(keepingWords: Bool) {
        if Self.running[saved.id] === self { Self.running[saved.id] = nil }
        if !keepingWords { saved.clear() }
    }

    // MARK: Words

    func judge(_ word: String) -> HuntVerdict {
        if words.contains(word) { return .repeated }
        if findable.contains(word) { return .found }
        return word.count < WordHunt.minWordLength ? .tooShort : .notAWord
    }

    /// The finger went over these tiles.
    func enter(_ path: [Int]) {
        // A single tile is a touch by accident.
        guard phase == .hunting, !isDeleted, let grid, path.count > 1 else { return }
        let word = grid.spell(path)
        let attempt = HuntAttempt(word: word, verdict: judge(word), number: (attempt?.number ?? 0) + 1)
        self.attempt = attempt
        if attempt.verdict == .found {
            words.append(word)
            saved.save(words)
        }
        AccessibilityNotification.Announcement(WordHuntText.spoken(attempt)).post()
    }
}

/// The tiles of the next word. A swipe enters its word when the finger lifts. Tapping works too: one
/// tile after another, and the last one again to enter the word.
@MainActor
@Observable
final class HuntTrace {
    /// How far from the middle of a tile a finger still counts, in tiles. Going diagonally then
    /// doesn't touch the tiles beside it.
    private static let reach = 0.4

    private(set) var path: [Int] = []

    /// What was tapped before this touch.
    @ObservationIgnored private var tapped: [Int] = []
    @ObservationIgnored private var isSwipe = false
    /// Where the finger was last, in tiles from the top left of the board. Nil while it is up.
    @ObservationIgnored private var last: CGPoint?
    /// Tells touches apart.
    @ObservationIgnored private(set) var touch = 0

    var isDown: Bool { last != nil }

    /// The tile at a point. Nil between tiles, unless `isAnywhere`.
    static func tile(at point: CGPoint, isAnywhere: Bool = false) -> Int? {
        let places = 0..<WordHunt.gridSize
        let (row, column) = (Int(point.y.rounded(.down)), Int(point.x.rounded(.down)))
        guard places.contains(row), places.contains(column) else { return nil }
        let distance = hypot(point.x - Double(column) - 0.5, point.y - Double(row) - 0.5)
        return isAnywhere || distance <= reach ? row * WordHunt.gridSize + column : nil
    }

    /// The finger is at a point, in tiles from the top left of the board.
    func move(to point: CGPoint) {
        guard let from = last else {
            guard let tile = Self.tile(at: point, isAnywhere: true) else { return }
            touch += 1
            last = point
            press(tile)
            return
        }
        last = point
        // Every tile on the way, also when the finger was too fast for the screen to see it on each.
        let steps = max(1, Int((hypot(point.x - from.x, point.y - from.y) * 8).rounded(.up)))
        for step in 1...steps {
            let part = Double(step) / Double(steps)
            let between = CGPoint(x: from.x + (point.x - from.x) * part, y: from.y + (point.y - from.y) * part)
            guard let tile = Self.tile(at: between) else { continue }
            let next = HuntGrid.extended(path, to: tile)
            if next != path {
                path = next
                isSwipe = true
            }
        }
    }

    private func press(_ tile: Int) {
        tapped = path
        isSwipe = false
        let goesOn = tapped.last.map { HuntGrid.areNeighbors($0, tile) } == true && !tapped.contains(tile)
        path = goesOn ? tapped + [tile] : [tile]
    }

    /// The finger lifts. Returns the tiles of a word to enter; nil while it is being tapped.
    func release() -> [Int]? {
        guard isDown else { return nil }
        last = nil
        return entered()
    }

    private func entered() -> [Int]? {
        let entered: [Int]
        if isSwipe {
            entered = path
        } else if let end = tapped.last, path == [end] {
            entered = tapped
        } else {
            return nil
        }
        path = []
        return entered
    }

    /// For VoiceOver.
    func tap(_ tile: Int) -> [Int]? {
        press(tile)
        return entered()
    }

    /// iOS took the touch away, such as for an alert.
    func cancel(touch: Int) {
        guard isDown, touch == self.touch else { return }
        last = nil
        path = []
    }
}

// MARK: - The screen

/// What the screen of Word Hunt shows, as plain values. The letters come from `WordHuntPlay`.
enum WordHuntContent: Equatable {
    struct Ready: Equatable {
        /// Why this game opened instead of a new one.
        var notice: String?
        var played: String
        var canPlay: Bool
        /// "Play" or "Continue".
        var action = GameCardState.play
        var isJoining = false
        var errorText: String?
    }

    struct Results: Equatable {
        var notice: String?
        /// "You scored 3,100 points with 4 words"; nil when this person isn't in the scores.
        var own: String?
        /// Who won, or how many have finished so far.
        var status: String
        var scores: [PlayerScore]
        /// This person's own, longest first.
        var words: [String]
    }

    case loading
    case ready(Ready)
    case hunting
    case sending
    case sendFailed(String)
    case results(Results)
    case message(String)

    @MainActor
    init(play: WordHuntPlay, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if play.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        switch play.phase {
        case .hunting:
            self = .hunting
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
                    notice: play.today?.message(for: WordHunt.title),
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
        play: WordHuntPlay, followed: FollowedGame?, uid: String, name: (String) -> String?
    ) -> WordHuntContent {
        guard let all = followed?.results?.wordHunt
            ?? play.own.map({ WordHuntResults(scores: $0.scores, bestWords: $0.bestWords) }) else {
            let isRefused = followed?.isUnavailable == true || followed?.areResultsUnavailable == true
            return isRefused ? .message("The results can't be opened right now.") : .loading
        }
        let playedIds = followed?.game?.playedIds ?? []
        var scores = WordHuntText.scores(
            // Right after sending, the reply can know of someone the game doesn't list here yet.
            playedIds: playedIds + all.scores.keys.filter { !playedIds.contains($0) }.sorted(),
            results: all, name: name
        )
        let isFinished = followed?.game?.isFinished == true || play.own?.finished == true
        let status = isFinished
            ? WordHuntText.winnerText(scores) ?? TriviaText.nobodyPlayed
            : "\(WordGuessText.played(scores.count)). The winner shows here when the game ends."
        // Nobody has won yet while others can still play.
        if !isFinished { for index in scores.indices { scores[index].isWinner = false } }
        let count = play.own.map { " with \(WordHuntText.words($0.words.count))" } ?? ""
        return .results(Results(
            // Not after playing it just now.
            notice: play.notice ?? (play.today == .played ? play.today?.message(for: WordHunt.title, canPlayAgain: true) : nil),
            own: (play.own?.score ?? all.scores[uid]).map { "You scored \(GemBlitzText.points($0))\(count)" },
            status: status,
            scores: scores,
            // Those of the same length stay in the order they were found.
            words: (play.own?.words ?? []).enumerated()
                .sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }.map(\.element)
        ))
    }
}
