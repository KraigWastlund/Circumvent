import Foundation
import Observation

/// Sudoku Mini: everyone in a chat gets the same Sudoku of the day, with 6 rows, 6 columns and boxes
/// of 2 rows by 3 columns, and the fastest wins. The server makes the puzzle, measures the time and
/// checks the full board; see `firebase/functions/src/sudokuMini.ts`.
enum SudokuMini {
    static let title = "Mini Sudoku"
    static let size = 6
    static let boxRows = 2
    static let boxColumns = 3
    static let cellCount = size * size

    /// Each wrong digit and each hint adds this to someone's time. Keep the same as in `sudokuMini.ts`.
    static let penaltySeconds = 10

    /// The other cells of each cell's row, column and box, which can't have the same digit.
    static let peers: [Set<Int>] = (0..<cellCount).map { cell in
        Set((0..<cellCount).filter {
            $0 != cell && ($0 / size == cell / size || $0 % size == cell % size || box($0) == box(cell))
        })
    }

    private static func box(_ cell: Int) -> Int { cell / size / boxRows * boxRows + cell % size / boxColumns }

    /// From "4265…", 0 for an empty cell. Nil for anything else.
    static func digits(_ board: String?) -> [Int]? {
        guard let board else { return nil }
        let digits = board.compactMap { character in "0123456".contains(character) ? character.wholeNumberValue : nil }
        return digits.count == cellCount && board.count == cellCount ? digits : nil
    }

    /// The full board. A real puzzle has only one; nil when there is none.
    static func solve(_ puzzle: [Int]) -> [Int]? {
        var cells = puzzle
        func fill() -> Bool {
            guard let cell = cells.firstIndex(of: 0) else { return true }
            for digit in 1...size where !peers[cell].contains(where: { cells[$0] == digit }) {
                cells[cell] = digit
                if fill() { return true }
            }
            cells[cell] = 0
            return false
        }
        return fill() ? cells : nil
    }

    /// The fastest, in the order they finished; several only with the same whole seconds. Keep the
    /// same as `sudokuWinnersOf` in `sudokuMini.ts`.
    static func winners(playedIds: [String], seconds: [String: Int]) -> [String] {
        guard let best = playedIds.compactMap({ seconds[$0] }).min() else { return [] }
        return playedIds.filter { seconds[$0] == best }
    }
}

/// One person's board. Right digits and hints stay: only Undo takes a right digit away again, and
/// nothing a hint. So nobody loses time by tapping the wrong cell.
struct SudokuGame: Equatable, Sendable {
    /// What Undo goes back to.
    private struct Step: Equatable, Sendable {
        var digits: [Int]
        var notes: [Set<Int>]
    }

    /// The digits that were there from the start; 0 elsewhere.
    let puzzle: [Int]
    let solution: [Int]
    private(set) var digits: [Int]
    /// Of each cell. Those of a cell with a digit don't show.
    private(set) var notes: [Set<Int>]
    private(set) var mistakes: Int
    /// The cells a hint filled.
    private(set) var hinted: Set<Int>
    private var earlier: [Step] = []

    /// Nil when the puzzle has no solution, so it isn't one.
    init?(puzzle: [Int]) {
        guard let solution = SudokuMini.solve(puzzle) else { return nil }
        self.init(puzzle: puzzle, solution: solution, digits: puzzle)
    }

    init(
        puzzle: [Int], solution: [Int], digits: [Int],
        notes: [Set<Int>] = Array(repeating: [], count: SudokuMini.cellCount), mistakes: Int = 0, hinted: Set<Int> = []
    ) {
        self.puzzle = puzzle
        self.solution = solution
        self.digits = digits
        self.notes = notes
        self.mistakes = mistakes
        self.hinted = hinted
    }

    var penalty: Int { (mistakes + hinted.count) * SudokuMini.penaltySeconds }
    var isSolved: Bool { digits == solution }
    var canUndo: Bool { !earlier.isEmpty }

    func isGiven(_ cell: Int) -> Bool { puzzle[cell] != 0 }
    func isWrong(_ cell: Int) -> Bool { digits[cell] != 0 && digits[cell] != solution[cell] }
    /// Whether something can still go in this cell.
    func isOpen(_ cell: Int) -> Bool { digits[cell] != solution[cell] }
    /// Whether there is something to erase.
    func canErase(_ cell: Int) -> Bool { isOpen(cell) && (digits[cell] != 0 || !notes[cell].isEmpty) }
    /// Every cell with this digit is right.
    func isComplete(_ digit: Int) -> Bool { solution.indices.allSatisfy { solution[$0] != digit || digits[$0] == digit } }

    /// The same digit again takes a wrong one away.
    mutating func enter(_ digit: Int, in cell: Int) {
        guard isOpen(cell) else { return }
        guard digits[cell] != digit else { return erase(cell) }
        put(digit, in: cell)
        if isWrong(cell) { mistakes += 1 }
    }

    /// Adds or removes a note.
    mutating func note(_ digit: Int, in cell: Int) {
        guard isOpen(cell) else { return }
        remember()
        digits[cell] = 0
        notes[cell].formSymmetricDifference([digit])
    }

    /// First a wrong digit, then the notes under it.
    mutating func erase(_ cell: Int) {
        guard canErase(cell) else { return }
        remember()
        if digits[cell] != 0 { digits[cell] = 0 } else { notes[cell] = [] }
    }

    mutating func hint(_ cell: Int) {
        guard isOpen(cell) else { return }
        put(solution[cell], in: cell)
        hinted.insert(cell)
    }

    /// Doesn't take back the time a mistake or a hint cost.
    mutating func undo() {
        // A step that only changed a cell a hint has filled since would look as if nothing happened.
        let shown = (digits, notes)
        while let step = earlier.popLast() {
            digits = step.digits
            for cell in hinted { digits[cell] = solution[cell] }
            notes = step.notes
            if (digits, notes) != shown { return }
        }
    }

    /// A right digit also leaves the notes of its row, column and box.
    private mutating func put(_ digit: Int, in cell: Int) {
        remember()
        digits[cell] = digit
        guard digit == solution[cell] else { return }
        for peer in SudokuMini.peers[cell] { notes[peer].remove(digit) }
    }

    private mutating func remember() {
        earlier.append(Step(digits: digits, notes: notes))
    }
}

// MARK: - What the server sends

/// `chats/{chatId}/games/{gameId}/results/current`, once this person may read it.
struct SudokuResults: Equatable, Sendable {
    var puzzle: [Int]
    var solution: [Int]
    /// The time of everyone who has solved it, with the penalties.
    var seconds: [String: Int]
    var mistakes: [String: Int]
    var hints: [String: Int]
}

extension SudokuResults {
    init?(data: [String: Any]) {
        guard let puzzle = SudokuMini.digits(data["puzzle"] as? String),
              let solution = SudokuMini.digits(data["solution"] as? String),
              let seconds = data["seconds"] as? [String: Int],
              let mistakes = data["mistakes"] as? [String: Int],
              let hints = data["hints"] as? [String: Int] else { return nil }
        self.init(puzzle: puzzle, solution: solution, seconds: seconds, mistakes: mistakes, hints: hints)
    }
}

/// What someone gets once they have solved it. Asking again gives the same.
struct SudokuResult: Decodable, Equatable, Sendable {
    var results: SudokuResults
    var finished: Bool

    private enum CodingKeys: String, CodingKey { case puzzle, solution, seconds, mistakes, hints, finished }

    init(results: SudokuResults, finished: Bool) {
        self.results = results
        self.finished = finished
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        results = SudokuResults(
            puzzle: try container.decodeBoard(forKey: .puzzle),
            solution: try container.decodeBoard(forKey: .solution),
            seconds: try container.decode([String: Int].self, forKey: .seconds),
            mistakes: try container.decode([String: Int].self, forKey: .mistakes),
            hints: try container.decode([String: Int].self, forKey: .hints)
        )
        finished = try container.decode(Bool.self, forKey: .finished)
    }
}

private extension KeyedDecodingContainer {
    func decodeBoard(forKey key: Key) throws -> [Int] {
        guard let digits = SudokuMini.digits(try decode(String.self, forKey: key)) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Not a board")
        }
        return digits
    }
}

/// The reply to Play: the puzzle, or the result of someone who has solved it.
enum SudokuEntry: Decodable, Equatable, Sendable {
    /// `seconds` is how long ago this person started. It runs on while the game is closed.
    case puzzle([Int], seconds: Int)
    case result(SudokuResult)

    private enum CodingKeys: String, CodingKey { case puzzle, seconds, result }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let result = try container.decodeIfPresent(SudokuResult.self, forKey: .result) {
            self = .result(result)
        } else {
            self = .puzzle(
                try container.decodeBoard(forKey: .puzzle), seconds: try container.decode(Int.self, forKey: .seconds)
            )
        }
    }
}

// MARK: - Wording

enum SudokuText {
    /// "1 mistake, 2 hints".
    static func detail(mistakes: Int, hints: Int) -> String {
        let hints = switch hints {
        case 0: ""
        case 1: ", 1 hint"
        default: ", \(hints) hints"
        }
        return LinksText.mistakes(mistakes) + hints
    }

    /// "Logan won Mini Sudoku in 1:05", as in the notification; see `sudokuResultText` in
    /// `sudokuMini.ts`.
    static func winner(names: [String], seconds: Int) -> String {
        let time = LinksText.time(seconds)
        guard names.count > 1 else { return "\(names.first ?? "Someone") won Mini Sudoku in \(time)" }
        return "\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1]) tied at Mini Sudoku in \(time)"
    }

    /// Everyone who has solved it, fastest first; the same times in the order they finished.
    static func scores(playedIds: [String], results: SudokuResults, name: (String) -> String?) -> [PlayerScore] {
        let winners = SudokuMini.winners(playedIds: playedIds, seconds: results.seconds)
        return playedIds.enumerated()
            .compactMap { index, uid in results.seconds[uid].map { (index, uid, $0) } }
            .sorted { ($0.2, $0.0) < ($1.2, $1.0) }
            .map { _, uid, seconds in
                let detail = detail(mistakes: results.mistakes[uid] ?? 0, hints: results.hints[uid] ?? 0)
                return PlayerScore(
                    id: uid, name: TriviaText.shownName(name(uid)), score: seconds, isWinner: winners.contains(uid),
                    text: LinksText.time(seconds), spoken: "\(LinksText.spokenTime(seconds)), \(detail)",
                    detail: "\(detail.prefix(1).uppercased())\(detail.dropFirst())"
                )
            }
    }

    static func winnerText(_ scores: [PlayerScore]) -> String? {
        let winners = scores.filter(\.isWinner)
        return winners.first.map { winner(names: winners.map(\.name), seconds: $0.score) }
    }

    /// Where a cell is, for VoiceOver.
    static func place(_ cell: Int) -> String {
        "Row \(cell / SudokuMini.size + 1), column \(cell % SudokuMini.size + 1)"
    }

    /// What is in a cell, for VoiceOver.
    static func content(_ game: SudokuGame, _ cell: Int) -> String {
        if game.isWrong(cell) { return "\(game.digits[cell]), wrong" }
        if game.digits[cell] != 0 { return "\(game.digits[cell])" }
        if game.notes[cell].isEmpty { return "Empty" }
        return "Empty, notes \(game.notes[cell].sorted().map(String.init).joined(separator: " "))"
    }
}

// MARK: - Playing

/// Keeps the boards that aren't sent yet on this device, with their notes, mistakes and hints. The
/// server only gets a full one. Leaving would otherwise also be a way to get rid of mistakes.
struct SudokuStore {
    private struct Entry: Codable {
        var puzzle: [Int]
        var digits: [Int]
        var notes: [Set<Int>]
        var mistakes: Int
        var hinted: Set<Int>
        var savedAt: Date
    }

    private static let key = "sudokuMiniBoards"
    /// Longer than any game stays open.
    private static let lifetime: TimeInterval = 3 * 24 * 60 * 60

    var defaults = UserDefaults.standard
    let uid: String
    let gameId: String

    private var id: String { "\(uid)/\(gameId)" }

    private func entries() -> [String: Entry] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    private func store(_ entries: [String: Entry], now: Date) {
        let recent = entries.filter { now.timeIntervalSince($0.value.savedAt) < Self.lifetime }
        defaults.set(try? JSONEncoder().encode(recent), forKey: Self.key)
    }

    /// The board as it was left, or the untouched one when there is none for this puzzle.
    func load(_ fresh: SudokuGame) -> SudokuGame {
        guard let entry = entries()[id], entry.puzzle == fresh.puzzle,
              entry.digits.count == SudokuMini.cellCount, entry.notes.count == SudokuMini.cellCount else { return fresh }
        return SudokuGame(
            puzzle: fresh.puzzle, solution: fresh.solution, digits: entry.digits, notes: entry.notes,
            mistakes: entry.mistakes, hinted: entry.hinted
        )
    }

    func save(_ game: SudokuGame, now: Date = Date()) {
        var all = entries()
        all[id] = Entry(
            puzzle: game.puzzle, digits: game.digits, notes: game.notes, mistakes: game.mistakes,
            hinted: game.hinted, savedAt: now
        )
        store(all, now: now)
    }

    func clear(now: Date = Date()) {
        var all = entries()
        guard all.removeValue(forKey: id) != nil else { return }
        store(all, now: now)
    }
}

/// One person's way through a game, from Play to the results.
struct SudokuSession: Equatable, Sendable {
    /// `sending` still shows the full board, also for a moment after the server has it.
    enum Phase: Equatable, Sendable { case ready, joining, playing, sending, results }

    private(set) var phase = Phase.ready
    /// Nil until it has begun.
    private(set) var game: SudokuGame?
    private(set) var selected: Int?
    /// Digits go in as notes.
    private(set) var isNoting = false
    /// By this device's clock.
    private(set) var startedAt = Date.distantPast
    /// When the board was full and right.
    private(set) var solvedAt: Date?
    /// What the last tap cost.
    private(set) var message: String?
    private(set) var own: SudokuResult?
    /// Shown above the results.
    private(set) var notice: String?
    /// Why Play or sending didn't work.
    private(set) var problem: String?
    private(set) var isDeleted = false
    /// Set when this game opened in place of a new one.
    private(set) var today: TodaysGame?

    init(today: TodaysGame? = nil) { self.today = today }

    mutating func startJoining() {
        phase = .joining
        problem = nil
    }

    mutating func began(_ game: SudokuGame, seconds: Int, now: Date) {
        phase = .playing
        self.game = game
        startedAt = now.addingTimeInterval(-Double(seconds))
        solvedAt = nil
        problem = nil
    }

    mutating func select(_ cell: Int) {
        guard phase == .playing else { return }
        selected = cell
        message = nil
    }

    mutating func toggleNotes() {
        guard phase == .playing else { return }
        isNoting.toggle()
    }

    /// Whether anything changed: not in a cell that is right already, for example.
    mutating func change(_ change: (inout SudokuGame) -> Void) -> Bool {
        guard phase == .playing, let old = game else { return false }
        var new = old
        change(&new)
        guard new != old else { return false }
        game = new
        let cost = "+\(SudokuMini.penaltySeconds) seconds"
        if new.mistakes > old.mistakes, let selected {
            message = "\(new.digits[selected]) is wrong: \(cost)"
        } else if new.hinted.count > old.hinted.count {
            message = "Hint: \(cost)"
        } else {
            message = nil
        }
        return true
    }

    mutating func startSending(now: Date) {
        phase = .sending
        // Trying again doesn't stop the clock: the server's runs until it has the board.
        solvedAt = now
        selected = nil
        message = nil
        problem = nil
    }

    mutating func finished(_ result: SudokuResult) {
        phase = .results
        own = result
        problem = nil
    }

    mutating func failed(_ failure: GameFailure) {
        switch failure {
        case .refused(.deleted):
            isDeleted = true
        case .refused(.ended):
            notice = phase == .sending
                ? "This game ended before you were done, so you're not in the scores." : failure.message
            problem = nil
            phase = .results
        case .refused(.notJoined):
            phase = .ready
            problem = failure.message
        default:
            if phase == .joining { phase = .ready }
            problem = failure.message
        }
    }

    mutating func cardDeleted() {
        isDeleted = true
    }
}

/// What the screen of Sudoku Mini shows, as plain values.
enum SudokuContent: Equatable, Sendable {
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
        var game: SudokuGame
        var selected: Int?
        var isNoting = false
        var startedAt: Date
        var solvedAt: Date?
        var message: String?

        var isSolved: Bool { solvedAt != nil }
        /// Something can go in the selected cell.
        var canEnter: Bool { !isSolved && selected.map(game.isOpen) == true }
        var canErase: Bool { !isSolved && selected.map(game.canErase) == true }
        var canUndo: Bool { !isSolved && game.canUndo }

        /// With the penalties so far.
        func seconds(at date: Date) -> Int {
            // The clock's tick can be a hair early, which would show the same second twice.
            max(0, Int((solvedAt ?? date).timeIntervalSince(startedAt) + 0.05)) + game.penalty
        }
    }

    struct Results: Equatable, Sendable {
        var notice: String?
        /// "You solved it in 1:55"; nil when this person wasn't done.
        var own: String?
        /// "1 mistake, 2 hints".
        var ownDetail: String?
        /// Who won, or how many have finished so far.
        var status: String
        var scores: [PlayerScore]
        var solution: SudokuGame
    }

    case loading
    case ready(Ready)
    case playing(Board)
    case sendFailed(String)
    case results(Results)
    case message(String)

    init(session: SudokuSession, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if session.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        switch session.phase {
        case .playing, .sending:
            if let problem = session.problem {
                self = .sendFailed(problem)
            } else if let game = session.game {
                self = .playing(Board(
                    game: game, selected: session.selected, isNoting: session.isNoting,
                    startedAt: session.startedAt, solvedAt: session.solvedAt, message: session.message
                ))
            } else {
                self = .loading
            }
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
                    notice: session.today?.message(for: SudokuMini.title),
                    played: WordGuessText.played(game.playedIds.count),
                    canPlay: game.hasPlace(for: uid),
                    action: isGoingOn ? GameCardState.goOn : GameCardState.play,
                    isJoining: isJoining,
                    errorText: session.problem
                ))
            }
        }
    }

    /// From this person's own result, the stored results, or both.
    private static func results(
        session: SudokuSession, followed: FollowedGame?, uid: String, name: (String) -> String?
    ) -> SudokuContent {
        let own = session.own
        guard var all = followed?.results?.sudokuMini ?? own?.results else {
            let isRefused = followed?.isUnavailable == true || followed?.areResultsUnavailable == true
            return isRefused ? .message("The results can't be opened right now.") : .loading
        }
        // Right after sending, each can know of someone the other doesn't have yet.
        if let own = own?.results {
            all.seconds.merge(own.seconds) { stored, _ in stored }
            all.mistakes.merge(own.mistakes) { stored, _ in stored }
            all.hints.merge(own.hints) { stored, _ in stored }
        }
        let playedIds = followed?.game?.playedIds ?? []
        var scores = SudokuText.scores(
            playedIds: playedIds + all.seconds.keys.filter { !playedIds.contains($0) }.sorted(),
            results: all, name: name
        )
        let isFinished = followed?.game?.isFinished == true || own?.finished == true
        let status = isFinished
            ? SudokuText.winnerText(scores) ?? TriviaText.nobodyPlayed
            : "\(WordGuessText.played(scores.count)). The winner shows here when the game ends."
        // Nobody has won yet while others can still play.
        if !isFinished { for index in scores.indices { scores[index].isWinner = false } }
        let mine = scores.first { $0.id == uid }
        return .results(Results(
            // Not after playing it just now.
            notice: session.notice
                ?? (session.today == .played ? session.today?.message(for: SudokuMini.title) : nil),
            own: mine.map { "You solved it in \($0.text)" },
            ownDetail: mine?.detail,
            status: status,
            scores: scores,
            solution: SudokuGame(puzzle: all.puzzle, solution: all.solution, digits: all.solution)
        ))
    }
}

/// Joining and sending the board. `GameRepository` in the app.
protocol SudokuPlaying: Sendable {
    /// Takes a place, which starts the time, or gets back to a game that was left. Both throw a
    /// `GameFailure`.
    func joinSudoku(chatId: String, gameId: String) async throws -> SudokuEntry
    /// Sends the full board, which stops the time. Only the first one counts.
    func submitSudoku(chatId: String, gameId: String, board: [Int], mistakes: Int, hints: Int) async throws -> SudokuResult
}

/// Runs a `SudokuSession`. The board is played on this device and kept after every change, so
/// closing the game loses nothing but time. The server gets it once it is full and right.
@MainActor
@Observable
final class SudokuPlay {
    let chatId: String
    let gameId: String
    private(set) var session: SudokuSession
    @ObservationIgnored private let server: SudokuPlaying
    @ObservationIgnored private let saved: SudokuStore
    /// How long the full board stays before the results.
    @ObservationIgnored private let lastLook: Duration
    @ObservationIgnored private var cancelCard: (() -> Void)?

    init(
        chatId: String, gameId: String, server: SudokuPlaying, saved: SudokuStore,
        today: TodaysGame? = nil, lastLook: Duration = .seconds(1)
    ) {
        session = SudokuSession(today: today)
        self.chatId = chatId
        self.gameId = gameId
        self.server = server
        self.saved = saved
        self.lastLook = lastLook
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
                switch try await server.joinSudoku(chatId: chatId, gameId: gameId) {
                case .puzzle(let puzzle, let seconds):
                    guard let fresh = SudokuGame(puzzle: puzzle) else { throw GameFailure.unknown }
                    let game = saved.load(fresh)
                    session.began(game, seconds: seconds, now: Date())
                    // It was full before, but never got there.
                    if game.isSolved { send() }
                case .result(let result):
                    finish(result)
                }
            } catch {
                failed(error)
            }
        }
    }

    func select(_ cell: Int) { session.select(cell) }

    func toggleNotes() { session.toggleNotes() }

    /// In the selected cell, like the ones below.
    func enter(_ digit: Int) {
        let isNoting = session.isNoting
        change { game, cell in
            if isNoting { game.note(digit, in: cell) } else { game.enter(digit, in: cell) }
        }
    }

    func erase() { change { $0.erase($1) } }

    func hint() { change { $0.hint($1) } }

    func undo() { apply { $0.undo() } }

    func retry() {
        if session.phase == .sending, session.problem != nil { send() }
    }

    private func change(_ change: (inout SudokuGame, Int) -> Void) {
        guard let cell = session.selected else { return }
        apply { change(&$0, cell) }
    }

    private func apply(_ change: (inout SudokuGame) -> Void) {
        guard session.change(change), let game = session.game else { return }
        saved.save(game)
        if game.isSolved { send() }
    }

    /// At once: the time runs until the server has it. Goes on when the screen is closed.
    private func send() {
        guard let game = session.game else { return }
        session.startSending(now: Date())
        Task {
            do {
                let result = try await server.submitSudoku(
                    chatId: chatId, gameId: gameId, board: game.digits, mistakes: game.mistakes, hints: game.hinted.count
                )
                saved.clear()
                try? await Task.sleep(for: lastLook)
                finish(result)
            } catch {
                failed(error)
            }
        }
    }

    private func finish(_ result: SudokuResult) {
        saved.clear()
        session.finished(result)
    }

    private func failed(_ error: Error) {
        let failure = error as? GameFailure ?? .unknown
        // Too late for this board. After any other problem it can be sent again.
        if failure == .refused(.ended) || failure == .refused(.deleted) { saved.clear() }
        session.failed(failure)
    }
}
