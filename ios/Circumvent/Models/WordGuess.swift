import Foundation
import Observation

/// Word Guess: everyone in a chat looks for the same word of five letters, in up to six guesses.
/// The server has the word and judges every guess; see `firebase/functions/src/wordGuess.ts`.
enum WordGuess {
    /// Keep these the same as in `wordGuess.ts`.
    static let wordLength = 5
    static let maxGuesses = 6

    static let title = "Word Guess"

    /// Everyone who found the word in the fewest guesses, in the order they finished. Nobody when
    /// nobody found it. Keep the same as `wordWinnersOf` in `wordGuess.ts`.
    static func winners(playedIds: [String], patterns: [String: [String]]) -> [String] {
        let solved = playedIds.filter { WordMark.isSolved(patterns[$0] ?? []) }
        let best = solved.compactMap { patterns[$0]?.count }.min()
        return solved.filter { patterns[$0]?.count == best }
    }
}

/// A chat has one game of Word Guess a day. This is how today's stands for someone who asked for
/// a new one. The names are what the server sends.
enum TodaysWordGuess: String, Sendable {
    /// They can still play it.
    case started
    /// They are done with it, or it has ended.
    case played

    var message: String {
        switch self {
        case .started: return "Today's Word Guess is already in this chat."
        case .played: return "Today's Word Guess is already played — come back tomorrow."
        }
    }
}

/// What a letter of a guess was judged.
enum WordMark: Character, Sendable {
    /// Ordered from least to most, for the keyboard.
    case absent = "a", present = "p", correct = "c"

    var rank: Int {
        switch self {
        case .absent: return 0
        case .present: return 1
        case .correct: return 2
        }
    }

    var spoken: String {
        switch self {
        case .absent: return "not in the word"
        case .present: return "in another spot"
        case .correct: return "correct"
        }
    }

    var emoji: String {
        switch self {
        case .absent: return "⬜"
        case .present: return "🟨"
        case .correct: return "🟩"
        }
    }

    /// One guess, as the server sends it: "cpaaa".
    static func row(_ marks: String) -> [WordMark] { marks.map { WordMark(rawValue: $0) ?? .absent } }

    static func isSolved(_ marks: [String]) -> Bool {
        marks.last == String(repeating: "c", count: WordGuess.wordLength)
    }
}

// MARK: - What the server sends

/// One person's guesses so far, and what each was judged.
struct WordBoard: Decodable, Equatable, Sendable {
    var guesses: [String] = []
    var marks: [String] = []

    /// The best each guessed letter has been judged, for the keyboard.
    var keys: [Character: WordMark] {
        var keys: [Character: WordMark] = [:]
        for (guess, marks) in zip(guesses, marks) {
            for (letter, mark) in zip(guess, WordMark.row(marks)) where mark.rank >= (keys[letter]?.rank ?? 0) {
                keys[letter] = mark
            }
        }
        return keys
    }
}

/// What someone gets once they have found the word or used every guess.
struct WordResult: Decodable, Equatable, Sendable {
    var word: String
    var guesses: [String]
    var marks: [String]
    var patterns: [String: [String]]
    var finished: Bool

    var board: WordBoard { WordBoard(guesses: guesses, marks: marks) }
}

/// The reply to Play and to every guess: always the whole board, or the result.
enum WordGuessEntry: Decodable, Equatable, Sendable {
    case board(WordBoard)
    case result(WordResult)

    private enum CodingKeys: String, CodingKey { case board, result }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let result = try container.decodeIfPresent(WordResult.self, forKey: .result) {
            self = .result(result)
        } else {
            self = .board(try container.decode(WordBoard.self, forKey: .board))
        }
    }
}

/// `chats/{chatId}/games/{gameId}/results/current`, once this person may read it.
struct WordGuessResults: Equatable, Sendable {
    var word: String
    /// What the guesses of everyone who is done were judged. Never the guesses themselves.
    var patterns: [String: [String]]
}

extension WordGuessResults {
    init?(data: [String: Any]) {
        guard let word = data["word"] as? String, let patterns = data["patterns"] as? [String: [String]] else { return nil }
        self.init(word: word, patterns: patterns)
    }
}

// MARK: - Wording

enum WordGuessText {
    static func played(_ count: Int) -> String {
        switch count {
        case 0: return "Nobody has finished yet"
        case 1: return "1 person has finished"
        default: return "\(count) people have finished"
        }
    }

    static func guesses(_ count: Int) -> String { count == 1 ? "1 guess" : "\(count) guesses" }

    /// "3/6", or "X/6" for someone who didn't find the word.
    static func score(_ marks: [String]) -> String {
        "\(WordMark.isSolved(marks) ? "\(marks.count)" : "X")/\(WordGuess.maxGuesses)"
    }

    /// "Logan won Word Guess in 3 guesses", as in the notification; see `wordResultText` in
    /// `wordGuess.ts`.
    static func winner(names: [String], guessCount: Int) -> String {
        guard let last = names.last else { return "Nobody found the word in Word Guess" }
        guard names.count > 1 else { return "\(last) won Word Guess in \(guesses(guessCount))" }
        return "\(names.dropLast().joined(separator: ", ")) and \(last) tied at Word Guess with \(guesses(guessCount))"
    }

    /// Everyone who is done: those who found the word first, by how few guesses they needed.
    static func scores(playedIds: [String], patterns: [String: [String]], name: (String) -> String?) -> [PlayerScore] {
        let winners = WordGuess.winners(playedIds: playedIds, patterns: patterns)
        func rank(_ marks: [String]) -> Int { WordMark.isSolved(marks) ? marks.count : .max }
        return playedIds.enumerated()
            .compactMap { index, uid in patterns[uid].map { (index: index, uid: uid, marks: $0) } }
            .sorted { (rank($0.marks), $0.index) < (rank($1.marks), $1.index) }
            .map { player in
                let isSolved = WordMark.isSolved(player.marks)
                return PlayerScore(
                    id: player.uid, name: TriviaText.shownName(name(player.uid)), score: player.marks.count,
                    isWinner: winners.contains(player.uid), text: score(player.marks),
                    spoken: isSolved ? guesses(player.marks.count) : "didn't find the word", pattern: player.marks
                )
            }
    }

    static func winnerText(_ scores: [PlayerScore]) -> String {
        let winners = scores.filter(\.isWinner)
        return winner(names: winners.map(\.name), guessCount: winners.first?.score ?? 0)
    }

    /// The colored tiles to send to others. Doesn't say the word or any guess.
    static func shared(_ marks: [String]) -> String {
        (["\(WordGuess.title) \(score(marks))"] + marks.map { WordMark.row($0).map(\.emoji).joined() })
            .joined(separator: "\n")
    }

    /// "C correct, R not in the word, …", for VoiceOver.
    static func spoken(_ guess: String, _ marks: String) -> String {
        zip(guess.uppercased(), WordMark.row(marks)).map { "\($0) \($1.spoken)" }.joined(separator: ", ")
    }
}

// MARK: - Playing

/// One person's way through a game, from Play to the results. The guesses are kept by the server,
/// so the game goes on where it was left. Only the word being typed is lost on closing.
struct WordGuessSession: Equatable, Sendable {
    /// `revealing` leaves time to see the last guess turn over.
    enum Phase: Equatable, Sendable { case ready, joining, guessing, revealing, results }

    private(set) var phase = Phase.ready
    private(set) var board = WordBoard()
    /// In lowercase, like everything the server knows.
    private(set) var typed = ""
    private(set) var isSending = false
    private(set) var own: WordResult?
    /// Shown above the results.
    private(set) var notice: String?
    /// Why Play or a guess didn't work.
    private(set) var errorText: String?
    /// Goes up whenever a guess isn't taken, so the row can shake.
    private(set) var refusals = 0
    private(set) var isDeleted = false
    /// Set when this game opened in place of a new one.
    private(set) var today: TodaysWordGuess?

    init(today: TodaysWordGuess? = nil) { self.today = today }

    private var canType: Bool { phase == .guessing && !isSending }

    mutating func startJoining() {
        phase = .joining
        errorText = nil
    }

    /// After Play, or when someone who is done opens the game again.
    mutating func entered(_ entry: WordGuessEntry) {
        errorText = nil
        switch entry {
        case .board(let board):
            self.board = board
            phase = .guessing
        case .result(let result):
            own = result
            board = result.board
            phase = .results
        }
    }

    mutating func type(_ letter: Character) {
        guard canType, typed.count < WordGuess.wordLength,
              let letter = letter.lowercased().first, ("a"..."z").contains(letter) else { return }
        typed.append(letter)
        errorText = nil
    }

    mutating func deleteLetter() {
        guard canType, !typed.isEmpty else { return }
        typed.removeLast()
        errorText = nil
    }

    /// The guess to send, with how many came before it. Nil when there is none.
    mutating func submit() -> (guess: String, turn: Int)? {
        guard canType else { return nil }
        guard typed.count == WordGuess.wordLength else {
            refuse("Not enough letters")
            return nil
        }
        isSending = true
        errorText = nil
        return (typed, board.guesses.count)
    }

    mutating func judged(_ entry: WordGuessEntry) {
        isSending = false
        typed = ""
        switch entry {
        case .board(let board):
            self.board = board
        case .result(let result):
            own = result
            board = result.board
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
            notice = phase == .guessing ? "This game ended before you finished." : failure.message
            errorText = nil
            phase = .results
        default:
            if phase == .joining {
                phase = .ready
                errorText = failure.message
            } else {
                // The word stays, so Enter tries again.
                refuse(failure.message)
            }
        }
    }

    mutating func cardDeleted() {
        isDeleted = true
    }

    private mutating func refuse(_ message: String) {
        errorText = message
        refusals += 1
    }
}

/// What the screen of Word Guess shows, as plain values.
enum WordGuessContent: Equatable, Sendable {
    struct Ready: Equatable, Sendable {
        /// Why this game opened instead of a new one.
        var notice: String?
        var played: String
        var canPlay: Bool
        var isJoining = false
        var errorText: String?
    }

    struct Guessing: Equatable, Sendable {
        var board: WordBoard
        var typed = ""
        var message: String?
        var isSending = false
        var refusals = 0
    }

    struct Results: Equatable, Sendable {
        var notice: String?
        /// "You got it in 3 guesses"; nil when this person didn't finish.
        var own: String?
        var word: String
        /// This person's own guesses, once the server has sent them.
        var board: WordBoard?
        /// The tiles to share; nil when this person didn't finish.
        var shared: String?
        /// Who won, or how many have finished so far.
        var status: String
        var scores: [PlayerScore]
    }

    case loading
    case ready(Ready)
    case guessing(Guessing)
    case results(Results)
    case message(String)

    init(session: WordGuessSession, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if session.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        switch session.phase {
        case .guessing, .revealing:
            self = .guessing(Guessing(
                board: session.board, typed: session.typed, message: session.errorText,
                isSending: session.isSending, refusals: session.refusals
            ))
        case .results:
            self = Self.results(session: session, followed: followed, uid: uid, name: name)
        case .ready, .joining:
            guard let followed, let game = followed.game else {
                self = followed?.isUnavailable == true ? .message("This game can't be opened right now.") : .loading
                return
            }
            if followed.canReadResults(uid) {
                self = Self.results(session: session, followed: followed, uid: uid, name: name)
            } else {
                self = .ready(Ready(
                    notice: session.today?.message,
                    played: WordGuessText.played(game.playedIds.count),
                    canPlay: game.hasPlace(for: uid),
                    isJoining: session.phase == .joining,
                    errorText: session.errorText
                ))
            }
        }
    }

    /// From this person's own result, the stored results, or both. The stored ones have the
    /// newest players, and only the own result has the person's guesses.
    private static func results(
        session: WordGuessSession, followed: FollowedGame?, uid: String, name: (String) -> String?
    ) -> WordGuessContent {
        let own = session.own
        let stored = followed?.results?.wordGuess
        guard let word = own?.word ?? stored?.word, let patterns = stored?.patterns ?? own?.patterns else {
            let isRefused = followed?.isUnavailable == true || followed?.areResultsUnavailable == true
            return isRefused ? .message("The results can't be opened right now.") : .loading
        }
        let playedIds = followed?.game?.playedIds ?? []
        var scores = WordGuessText.scores(
            // Right after the last guess, the reply can know of someone the game doesn't list yet.
            playedIds: playedIds + patterns.keys.filter { !playedIds.contains($0) }.sorted(),
            patterns: patterns, name: name
        )
        let isFinished = followed?.game?.isFinished == true || own?.finished == true
        let status = !isFinished
            ? "\(WordGuessText.played(scores.count)). The winner shows here when the game ends."
            : scores.isEmpty ? TriviaText.nobodyPlayed : WordGuessText.winnerText(scores)
        // Nobody has won yet while others can still play.
        if !isFinished { for index in scores.indices { scores[index].isWinner = false } }
        let marks = own?.marks ?? patterns[uid]
        return .results(Results(
            // Not after playing it just now.
            notice: session.notice ?? (session.today == .played ? session.today?.message : nil),
            own: marks.map {
                WordMark.isSolved($0) ? "You got it in \(WordGuessText.guesses($0.count))" : "You didn't find the word"
            },
            word: word,
            board: own?.board,
            shared: marks.map(WordGuessText.shared),
            status: status,
            scores: scores
        ))
    }
}

/// Joining and guessing. `GameRepository` in the app.
protocol WordGuessPlaying: Sendable {
    /// Both throw a `GameFailure`.
    func joinWordGuess(chatId: String, gameId: String) async throws -> WordGuessEntry
    /// - Parameter turn: How many guesses came before. A guess that is sent twice counts once.
    func guess(chatId: String, gameId: String, word: String, turn: Int) async throws -> WordGuessEntry
}

/// Runs a `WordGuessSession` against the server while the game screen is open.
@MainActor
@Observable
final class WordGuessPlay {
    let chatId: String
    let gameId: String
    private(set) var session: WordGuessSession
    @ObservationIgnored private let server: WordGuessPlaying
    /// How long the last guess stays on screen before the results.
    @ObservationIgnored private let revealTime: Duration
    @ObservationIgnored private var cancelCard: (() -> Void)?
    @ObservationIgnored private var isLoadingOwnResult = false

    init(
        chatId: String, gameId: String, server: WordGuessPlaying,
        today: TodaysWordGuess? = nil, revealTime: Duration = .seconds(2.4)
    ) {
        session = WordGuessSession(today: today)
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
                session.entered(try await server.joinWordGuess(chatId: chatId, gameId: gameId))
            } catch {
                session.failed(Self.failure(error))
            }
        }
    }

    /// Gets the guesses of someone who finished before, which only the server has. The results
    /// show without them until then, or if it fails.
    func loadOwnResult() {
        guard session.phase == .ready, !isLoadingOwnResult else { return }
        isLoadingOwnResult = true
        Task {
            defer { isLoadingOwnResult = false }
            do {
                let entry = try await server.joinWordGuess(chatId: chatId, gameId: gameId)
                if case .result = entry, session.phase == .ready { session.entered(entry) }
            } catch {
                if Self.failure(error) == .refused(.deleted) { session.cardDeleted() }
            }
        }
    }

    func type(_ letter: Character) { session.type(letter) }

    func deleteLetter() { session.deleteLetter() }

    func submit() {
        guard let (guess, turn) = session.submit() else { return }
        Task {
            do {
                session.judged(try await server.guess(chatId: chatId, gameId: gameId, word: guess, turn: turn))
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
