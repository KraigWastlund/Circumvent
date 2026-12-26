import Foundation
import Observation

/// Links: everyone in a chat gets the same 16 words of the day and sorts them into four groups of
/// four, with up to four mistakes. The server has the puzzles and judges every try; see
/// `firebase/functions/src/links.ts`.
enum Links {
    /// Keep these the same as in `links.ts`.
    static let groupSize = 4
    static let groupCount = 4
    static let maxMistakes = 4

    static let title = "Four of a Kind"

    /// Whether a try such as "1111" was a group. Each digit is the level of a word's group.
    static func isGroup(_ row: String) -> Bool { Set(row).count == 1 }
    static func found(_ pattern: [String]) -> Int { pattern.filter(isGroup).count }
    static func mistakes(_ pattern: [String]) -> Int { pattern.count - found(pattern) }

    /// Lowest first: most groups, then fewest mistakes, then fastest.
    fileprivate static func rank(_ uid: String, _ results: LinksResults) -> (Int, Int, Int) {
        let pattern = results.patterns[uid] ?? []
        return (-found(pattern), mistakes(pattern), results.seconds[uid] ?? 0)
    }

    /// Several only when groups, mistakes and time are all the same, in the order they finished.
    /// Nobody when nobody found a group. Keep the same as `linksWinnersOf` in `links.ts`.
    static func winners(playedIds: [String], results: LinksResults) -> [String] {
        let ranked = playedIds.filter { found(results.patterns[$0] ?? []) > 0 }
        guard let best = ranked.map({ rank($0, results) }).min(by: <) else { return [] }
        return ranked.filter { rank($0, results) == best }
    }
}

/// How hard a group is, easiest first, as the server numbers them.
enum LinksLevel: Int, CaseIterable, Sendable {
    case yellow, green, blue, purple

    var name: String {
        switch self {
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        }
    }

    var emoji: String {
        switch self {
        case .yellow: return "🟨"
        case .green: return "🟩"
        case .blue: return "🟦"
        case .purple: return "🟪"
        }
    }

    /// The colors of one try, from "0111".
    static func row(_ pattern: String) -> [LinksLevel] {
        pattern.compactMap { $0.wholeNumberValue.flatMap(LinksLevel.init) }
    }
}

/// What four words have in common. "___" in the name is where they go.
struct LinksGroup: Equatable, Sendable {
    var level: LinksLevel
    var name: String
    var words: [String]
}

// MARK: - What the server sends

/// Four words, and what they were judged.
struct LinksGuess: Decodable, Equatable, Sendable {
    enum Mark: String, Decodable, Sendable {
        case correct
        /// Three of the four belong together.
        case oneAway
        case wrong
    }

    var words: [String]
    var mark: Mark
}

/// One person's game so far.
struct LinksBoard: Equatable, Sendable {
    /// All 16, in the same order for everyone.
    var words: [String]
    var guesses: [LinksGuess] = []
    /// In the order they were found.
    var found: [LinksGroup] = []
    /// How long ago this person started. It runs on while the game is closed.
    var seconds = 0
}

/// `chats/{chatId}/games/{gameId}/results/current`, once this person may read it.
struct LinksResults: Equatable, Sendable {
    /// All four, easiest first.
    var groups: [LinksGroup]
    /// The colors of the tries of everyone who is done, never the words: "0111" for each.
    var patterns: [String: [String]]
    /// How long each of them took.
    var seconds: [String: Int]
}

extension LinksResults {
    init?(data: [String: Any]) {
        guard let list = data["groups"] as? [[String: Any]], list.count == Links.groupCount,
              let patterns = data["patterns"] as? [String: [String]],
              let seconds = data["seconds"] as? [String: Int] else { return nil }
        let groups = zip(LinksLevel.allCases, list).compactMap { level, group -> LinksGroup? in
            guard let name = group["name"] as? String, let words = group["words"] as? [String] else { return nil }
            return LinksGroup(level: level, name: name, words: words)
        }
        guard groups.count == list.count else { return nil }
        self.init(groups: groups, patterns: patterns, seconds: seconds)
    }
}

/// What someone gets once they have found every group or made every mistake.
struct LinksResult: Equatable, Sendable {
    var guesses: [LinksGuess]
    var results: LinksResults
    var finished: Bool
}

/// The reply to Play and to every try: always the whole board, or the result.
enum LinksEntry: Decodable, Equatable, Sendable {
    case board(LinksBoard)
    case result(LinksResult)

    private enum CodingKeys: String, CodingKey { case board, result }

    private struct Group: Decodable {
        /// Left out when all four are sent, easiest first.
        var level: Int?
        var name: String
        var words: [String]
    }

    private struct Board: Decodable {
        var words: [String]
        var guesses: [LinksGuess]
        var found: [Group]
        var seconds: Int
    }

    private struct Result: Decodable {
        var groups: [Group]
        var guesses: [LinksGuess]
        var patterns: [String: [String]]
        var seconds: [String: Int]
        var finished: Bool
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func groups(_ groups: [Group], for key: CodingKeys) throws -> [LinksGroup] {
            try groups.enumerated().map { index, group in
                guard let level = LinksLevel(rawValue: group.level ?? index) else {
                    throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Unknown level")
                }
                return LinksGroup(level: level, name: group.name, words: group.words)
            }
        }
        if let result = try container.decodeIfPresent(Result.self, forKey: .result) {
            self = .result(LinksResult(
                guesses: result.guesses,
                results: LinksResults(
                    groups: try groups(result.groups, for: .result), patterns: result.patterns, seconds: result.seconds
                ),
                finished: result.finished
            ))
        } else {
            let board = try container.decode(Board.self, forKey: .board)
            self = .board(LinksBoard(
                words: board.words, guesses: board.guesses, found: try groups(board.found, for: .board),
                seconds: board.seconds
            ))
        }
    }
}

// MARK: - Wording

enum LinksText {
    static func mistakes(_ count: Int) -> String {
        switch count {
        case 0: return "no mistakes"
        case 1: return "1 mistake"
        default: return "\(count) mistakes"
        }
    }

    /// "2:05", or "1:02:05" for someone who took a break.
    static func time(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds % 60)
            : String(format: "%d:%02d", minutes, seconds % 60)
    }

    /// "2 minutes 5 seconds", for VoiceOver.
    static func spokenTime(_ seconds: Int) -> String {
        let parts = [(seconds / 3600, "hour"), (seconds / 60 % 60, "minute"), (seconds % 60, "second")]
            .filter { $0.0 > 0 }
            .map { count, unit in count == 1 ? "1 \(unit)" : "\(count) \(unit)s" }
        return parts.isEmpty ? "0 seconds" : parts.joined(separator: " ")
    }

    /// "4/4": the groups someone found.
    static func points(_ pattern: [String]) -> String { "\(Links.found(pattern))/\(Links.groupCount)" }

    /// "1 mistake, 2:05": what decides between people with as many groups.
    static func detail(_ pattern: [String], seconds: Int) -> String {
        let mistakes = mistakes(Links.mistakes(pattern))
        return "\(mistakes.prefix(1).uppercased())\(mistakes.dropFirst()), \(time(seconds))"
    }

    /// "Logan won Four of a Kind with all 4 groups", as in the notification; see `linksResultText` in
    /// `links.ts`.
    static func winner(names: [String], found: Int) -> String {
        guard let last = names.last else { return "Nobody found a group in Four of a Kind" }
        let groups = found == Links.groupCount ? "all \(found) groups" : "\(found) of \(Links.groupCount) groups"
        guard names.count > 1 else { return "\(last) won Four of a Kind with \(groups)" }
        return "\(names.dropLast().joined(separator: ", ")) and \(last) tied at Four of a Kind with \(groups)"
    }

    /// Everyone who is done, best first.
    static func scores(playedIds: [String], results: LinksResults, name: (String) -> String?) -> [PlayerScore] {
        let winners = Links.winners(playedIds: playedIds, results: results)
        let places = Dictionary(playedIds.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let done = playedIds.filter { results.patterns[$0] != nil }.sorted { one, other in
            let (oneRank, otherRank) = (Links.rank(one, results), Links.rank(other, results))
            return oneRank == otherRank ? places[one, default: 0] < places[other, default: 0] : oneRank < otherRank
        }
        return done.map { uid -> PlayerScore in
            let pattern = results.patterns[uid] ?? []
            let seconds = results.seconds[uid] ?? 0
            let groups = "\(Links.found(pattern)) of \(Links.groupCount) groups"
            return PlayerScore(
                id: uid, name: TriviaText.shownName(name(uid)), score: Links.found(pattern),
                isWinner: winners.contains(uid), text: points(pattern),
                spoken: "\(groups) with \(mistakes(Links.mistakes(pattern))) in \(spokenTime(seconds))",
                detail: detail(pattern, seconds: seconds), linksPattern: pattern
            )
        }
    }

    static func winnerText(_ scores: [PlayerScore]) -> String {
        let winners = scores.filter(\.isWinner)
        return winner(names: winners.map(\.name), found: winners.first?.score ?? 0)
    }

    /// The colored squares to send to others. Gives no words away.
    static func shared(_ pattern: [String]) -> String {
        "\(Links.title) \(points(pattern))\n\n"
            + pattern.map { LinksLevel.row($0).map(\.emoji).joined() }.joined(separator: "\n")
    }

    static func own(_ pattern: [String]) -> String {
        switch Links.found(pattern) {
        case Links.groupCount: return "You found all \(Links.groupCount) groups"
        case 0: return "You didn't find a group"
        case let found: return "You found \(found) of \(Links.groupCount) groups"
        }
    }
}

// MARK: - Playing

/// One person's way through a game, from Play to the results. The tries are kept by the server,
/// so the game goes on where it was left. Only the order of the words and which ones are selected
/// are lost on closing.
struct LinksSession: Equatable, Sendable {
    /// `revealing` leaves time to see all four groups on the board.
    enum Phase: Equatable, Sendable { case ready, joining, playing, revealing, results }

    private(set) var phase = Phase.ready
    /// Those that aren't in a found group, in the order they are on the board.
    private(set) var words: [String] = []
    private(set) var guesses: [LinksGuess] = []
    private(set) var found: [LinksGroup] = []
    /// In the order they were tapped.
    private(set) var selected: [String] = []
    /// By this device's clock.
    private(set) var startedAt = Date.distantPast
    private(set) var isSending = false
    /// "One away!", or why Play or a try didn't work.
    private(set) var message: String?
    /// Goes up whenever a try isn't a group, so the words can shake.
    private(set) var misses = 0
    private(set) var own: LinksResult?
    /// Shown above the results.
    private(set) var notice: String?
    private(set) var isDeleted = false
    /// Set when this game opened in place of a new one.
    private(set) var today: TodaysGame?

    init(today: TodaysGame? = nil) { self.today = today }

    var canSelect: Bool { phase == .playing && !isSending }
    var canSubmit: Bool { canSelect && selected.count == Links.groupSize }
    var mistakesLeft: Int { Links.maxMistakes - guesses.filter { $0.mark != .correct }.count }

    mutating func startJoining() {
        phase = .joining
        message = nil
    }

    /// After Play, or when getting back to a game.
    mutating func entered(_ entry: LinksEntry, now: Date) {
        message = nil
        switch entry {
        case .board(let board):
            phase = .playing
            show(board, now: now)
        case .result(let result):
            own = result
            phase = .results
        }
    }

    /// Selects a word, or takes it back. A fifth one does nothing.
    mutating func toggle(_ word: String) {
        guard canSelect, words.contains(word) else { return }
        if let index = selected.firstIndex(of: word) {
            selected.remove(at: index)
        } else if selected.count < Links.groupSize {
            selected.append(word)
        } else {
            return
        }
        message = nil
    }

    mutating func deselectAll() {
        guard canSelect else { return }
        selected = []
        message = nil
    }

    mutating func shuffle(using generator: inout some RandomNumberGenerator) {
        guard canSelect else { return }
        words.shuffle(using: &generator)
    }

    /// The words to send, with how many tries came before. Nil when there is nothing to send.
    mutating func submit() -> (words: [String], turn: Int)? {
        guard canSubmit else { return nil }
        // The server wouldn't count it either.
        guard !guesses.contains(where: { Set($0.words) == Set(selected) }) else {
            message = "You already tried those four."
            misses += 1
            return nil
        }
        isSending = true
        message = nil
        return (selected, guesses.count)
    }

    mutating func judged(_ entry: LinksEntry, now: Date) {
        isSending = false
        let all: [LinksGuess]
        switch entry {
        case .board(let board): all = board.guesses
        case .result(let result): all = result.guesses
        }
        // Not when this try wasn't counted, because another device was faster.
        let mark = all.indices.contains(guesses.count) && Set(all[guesses.count].words) == Set(selected)
            ? all[guesses.count].mark : nil
        if let mark, mark != .correct { misses += 1 }
        switch entry {
        case .board(let board):
            show(board, now: now)
            switch mark {
            case .oneAway: message = "One away!"
            case .wrong: message = "Not a group."
            case .correct, nil: message = nil
            }
        case .result(let result):
            own = result
            guesses = all
            // Those that weren't found come last.
            found += result.results.groups.filter { group in !found.contains { $0.level == group.level } }
            words = []
            selected = []
            message = all.filter { $0.mark == .correct }.count == Links.groupCount
                ? "You found them all!" : "No mistakes left."
            phase = .revealing
        }
    }

    mutating func revealed() {
        if phase == .revealing { phase = .results }
    }

    mutating func failed(_ failure: GameFailure) {
        isSending = false
        switch failure {
        case .refused(.deleted):
            isDeleted = true
        case .refused(.ended):
            notice = phase == .playing ? "This game ended before you finished." : failure.message
            message = nil
            phase = .results
        case .refused(.notJoined):
            phase = .ready
            message = failure.message
        default:
            // The words stay selected, so Submit tries again.
            if phase == .joining { phase = .ready }
            message = failure.message
        }
    }

    mutating func cardDeleted() {
        isDeleted = true
    }

    /// Keeps the order the words were shuffled to.
    private mutating func show(_ board: LinksBoard, now: Date) {
        let gone = Set(board.found.flatMap(\.words))
        words = (words.isEmpty ? board.words : words).filter { !gone.contains($0) }
        selected.removeAll { gone.contains($0) }
        guesses = board.guesses
        found = board.found
        let startedAt = now.addingTimeInterval(-Double(board.seconds))
        // The server's whole seconds differ a little every time. The clock shouldn't jump for that.
        if abs(startedAt.timeIntervalSince(self.startedAt)) > 2 { self.startedAt = startedAt }
    }
}

/// What the screen of Links shows, as plain values.
enum LinksContent: Equatable, Sendable {
    struct Ready: Equatable, Sendable {
        /// Why this game opened instead of a new one.
        var notice: String?
        var played: String
        var canPlay: Bool
        /// "Play" or "Continue".
        var action = GameCardState.play
        var isJoining = false
        var errorText: String?
    }

    struct Board: Equatable, Sendable {
        var found: [LinksGroup] = []
        /// Those that are still to be sorted.
        var words: [String]
        var selected: [String] = []
        var mistakesLeft = Links.maxMistakes
        var startedAt: Date
        /// How long it took, once it is over.
        var finalSeconds: Int?
        var message: String?
        var misses = 0
        var isSending = false
        var canSelect = true
        var canSubmit = false
    }

    struct Results: Equatable, Sendable {
        var notice: String?
        /// "You found all 4 groups"; nil when this person didn't finish.
        var own: String?
        /// "1 mistake, 2:05".
        var ownDetail: String?
        /// The squares to share; nil when this person didn't finish.
        var shared: String?
        var groups: [LinksGroup]
        /// Who won, or how many have finished so far.
        var status: String
        var scores: [PlayerScore]
    }

    case loading
    case ready(Ready)
    case playing(Board)
    case results(Results)
    case message(String)

    init(session: LinksSession, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if session.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        switch session.phase {
        case .playing, .revealing:
            self = .playing(Board(
                found: session.found, words: session.words, selected: session.selected,
                mistakesLeft: session.mistakesLeft, startedAt: session.startedAt,
                finalSeconds: session.own?.results.seconds[uid], message: session.message, misses: session.misses,
                isSending: session.isSending, canSelect: session.canSelect, canSubmit: session.canSubmit
            ))
        case .results:
            self = Self.results(session: session, followed: followed, uid: uid, name: name)
        case .ready, .joining:
            guard let followed, let game = followed.game else {
                self = followed?.isUnavailable == true ? .message("This game can't be opened right now.") : .loading
                return
            }
            let isJoining = session.phase == .joining
            let isGoingOn = game.playerIds.contains(uid)
            if followed.canReadResults(uid) {
                self = Self.results(session: session, followed: followed, uid: uid, name: name)
            } else if isGoingOn, isJoining {
                // Getting back to a game needs no Play.
                self = .loading
            } else {
                self = .ready(Ready(
                    notice: session.today?.message(for: Links.title),
                    played: WordGuessText.played(game.playedIds.count),
                    canPlay: game.hasPlace(for: uid),
                    action: isGoingOn ? GameCardState.goOn : GameCardState.play,
                    isJoining: isJoining,
                    errorText: session.message
                ))
            }
        }
    }

    /// From this person's own result, the stored results, or both.
    private static func results(
        session: LinksSession, followed: FollowedGame?, uid: String, name: (String) -> String?
    ) -> LinksContent {
        let own = session.own
        let stored = followed?.results?.links
        guard var all = stored ?? own?.results else {
            let isRefused = followed?.isUnavailable == true || followed?.areResultsUnavailable == true
            return isRefused ? .message("The results can't be opened right now.") : .loading
        }
        // Right after the last try, each can know of someone the other doesn't have yet.
        if let own {
            all.patterns.merge(own.results.patterns) { stored, _ in stored }
            all.seconds.merge(own.results.seconds) { stored, _ in stored }
        }
        let playedIds = followed?.game?.playedIds ?? []
        var scores = LinksText.scores(
            playedIds: playedIds + all.patterns.keys.filter { !playedIds.contains($0) }.sorted(),
            results: all, name: name
        )
        let isFinished = followed?.game?.isFinished == true || own?.finished == true
        let status = !isFinished
            ? "\(WordGuessText.played(scores.count)). The winner shows here when the game ends."
            : scores.isEmpty ? TriviaText.nobodyPlayed : LinksText.winnerText(scores)
        // Nobody has won yet while others can still play.
        if !isFinished { for index in scores.indices { scores[index].isWinner = false } }
        let pattern = all.patterns[uid]
        return .results(Results(
            // Not after playing it just now.
            notice: session.notice ?? (session.today == .played ? session.today?.message(for: Links.title) : nil),
            own: pattern.map(LinksText.own),
            ownDetail: pattern.map { LinksText.detail($0, seconds: all.seconds[uid] ?? 0) },
            shared: pattern.map(LinksText.shared),
            groups: all.groups,
            status: status,
            scores: scores
        ))
    }
}

/// Joining and trying words. `GameRepository` in the app.
protocol LinksPlaying: Sendable {
    /// Takes a place, which starts the time, or gets back to a game that was left. Both throw a
    /// `GameFailure`.
    func joinLinks(chatId: String, gameId: String) async throws -> LinksEntry
    /// - Parameter turn: How many tries came before. One that is sent twice counts once.
    func guessLinks(chatId: String, gameId: String, words: [String], turn: Int) async throws -> LinksEntry
}

/// Runs a `LinksSession` against the server while the game screen is open.
@MainActor
@Observable
final class LinksPlay {
    let chatId: String
    let gameId: String
    private(set) var session: LinksSession
    @ObservationIgnored private let server: LinksPlaying
    /// How long all four groups stay on the board before the results.
    @ObservationIgnored private let revealTime: Duration
    @ObservationIgnored private var cancelCard: (() -> Void)?

    init(
        chatId: String, gameId: String, server: LinksPlaying,
        today: TodaysGame? = nil, revealTime: Duration = .seconds(2.5)
    ) {
        session = LinksSession(today: today)
        self.chatId = chatId
        self.gameId = gameId
        self.server = server
        self.revealTime = revealTime
    }

    /// As in `GamePlay`: the thread stops listening while another chat is on top of it.
    func followCard(_ listen: (@escaping (Message?) -> Void) -> () -> Void) {
        guard cancelCard == nil else { return }
        cancelCard = listen { [weak self] card in
            guard card?.isDeleted == true else { return }
            MainActor.assumeIsolated { self?.session.cardDeleted() }
        }
    }

    func stopFollowingCard() {
        cancelCard?()
        cancelCard = nil
    }

    /// Takes a place, or goes on with a game that was left. Looking at a game doesn't do this.
    func play() {
        guard session.phase == .ready else { return }
        session.startJoining()
        Task {
            do {
                session.entered(try await server.joinLinks(chatId: chatId, gameId: gameId), now: Date())
            } catch {
                session.failed(Self.failure(error))
            }
        }
    }

    func toggle(_ word: String) { session.toggle(word) }

    func deselectAll() { session.deselectAll() }

    func shuffle() {
        var generator = SystemRandomNumberGenerator()
        session.shuffle(using: &generator)
    }

    func submit() {
        guard let (words, turn) = session.submit() else { return }
        Task {
            do {
                let entry = try await server.guessLinks(chatId: chatId, gameId: gameId, words: words, turn: turn)
                session.judged(entry, now: Date())
            } catch {
                session.failed(Self.failure(error))
            }
            if session.phase == .revealing {
                try? await Task.sleep(for: revealTime)
                session.revealed()
            }
        }
    }

    private static func failure(_ error: Error) -> GameFailure { error as? GameFailure ?? .unknown }
}
