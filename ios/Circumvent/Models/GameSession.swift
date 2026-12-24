import Foundation
import Observation

/// One person's way through a game, from Play to the results. Plain values, so every step can be
/// tested. Nothing of it is kept: closing the screen and playing again starts at question 1.
struct GameSession: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case ready, joining, answering, sending, results }

    private(set) var phase = Phase.ready
    private(set) var questions: [TriviaQuestion] = []
    /// Choices for the questions that are behind.
    private(set) var picks: [Int] = []
    /// The choice for the current question, until Next.
    private(set) var choice: Int?
    /// This person's own result, once the server has sent it.
    private(set) var own: TriviaResult?
    /// Shown above the results.
    private(set) var notice: String?
    /// Why Play or sending didn't work.
    private(set) var errorText: String?
    private(set) var isDeleted = false

    /// Closing now would lose answers.
    var hasUnsentAnswers: Bool {
        switch phase {
        case .answering: return choice != nil || !picks.isEmpty
        case .sending: return errorText != nil
        case .ready, .joining, .results: return false
        }
    }

    /// Swiping the screen away would be too easy to do by accident.
    var blocksSwipe: Bool { hasUnsentAnswers || phase == .sending }

    mutating func startJoining() {
        phase = .joining
        errorText = nil
    }

    mutating func entered(_ entry: GameEntry) {
        errorText = nil
        switch entry {
        case .questions(let questions):
            self.questions = questions
            picks = []
            choice = nil
            phase = .answering
        case .result(let result):
            own = result
            phase = .results
        }
    }

    mutating func choose(_ index: Int) {
        guard phase == .answering, questions[picks.count].choices.indices.contains(index) else { return }
        choice = index
    }

    /// Goes on to the next question. After the last one the picks are ready to send.
    mutating func next() {
        guard phase == .answering, let choice else { return }
        picks.append(choice)
        self.choice = nil
        if picks.count == questions.count { phase = .sending }
    }

    mutating func retrySending() {
        errorText = nil
    }

    mutating func sent(_ result: TriviaResult) {
        own = result
        errorText = nil
        phase = .results
    }

    mutating func failed(_ failure: GameFailure) {
        switch failure {
        case .refused(.deleted):
            isDeleted = true
        case .refused(.ended):
            notice = phase == .sending
                ? "This game has ended, so your answers weren't counted."
                : failure.message
            errorText = nil
            phase = .results
        default:
            if phase == .joining { phase = .ready }
            errorText = failure.message
        }
    }

    mutating func cardDeleted() {
        isDeleted = true
    }
}

/// What the game screen shows, as plain values.
enum GameScreenContent: Equatable, Sendable {
    struct Ready: Equatable, Sendable {
        var played: String
        var canPlay: Bool
        var isJoining = false
        var errorText: String?
    }

    struct Question: Equatable, Sendable {
        /// Counted from 1.
        var number: Int
        var total: Int
        var question: TriviaQuestion
        var choice: Int?
    }

    struct Results: Equatable, Sendable {
        struct Row: Equatable, Sendable {
            var question: String
            var rightChoice: String
            /// Nil when this person didn't play.
            var isRight: Bool?
            /// Only when it was wrong.
            var ownChoice: String?
        }

        var notice: String?
        /// "You got 8 out of 10"; nil when this person didn't play.
        var own: String?
        /// Who won, or how many have played so far.
        var status: String
        var scores: [PlayerScore]
        var questions: [Row]
    }

    case loading
    case ready(Ready)
    case question(Question)
    case sending
    case sendFailed(String)
    case results(Results)
    case message(String)

    init(session: GameSession, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if session.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        switch session.phase {
        case .answering:
            self = .question(Question(
                number: session.picks.count + 1, total: session.questions.count,
                question: session.questions[session.picks.count], choice: session.choice
            ))
        case .sending:
            self = session.errorText.map(Self.sendFailed) ?? .sending
        case .results:
            self = Self.results(session: session, followed: followed, name: name)
        case .ready, .joining:
            guard let followed, let game = followed.game else {
                self = followed?.isUnavailable == true ? .message("This game can't be opened right now.") : .loading
                return
            }
            if followed.canReadResults(uid) {
                self = Self.results(session: session, followed: followed, name: name)
            } else {
                self = .ready(Ready(
                    played: TriviaText.played(game.playedIds.count),
                    canPlay: game.hasPlace(for: uid),
                    isJoining: session.phase == .joining,
                    errorText: session.errorText
                ))
            }
        }
    }

    /// From this person's own result, the stored results, or both. The stored ones have the
    /// newest scores, and only the own result has the person's picks.
    private static func results(
        session: GameSession, followed: FollowedGame?, name: (String) -> String?
    ) -> GameScreenContent {
        let own = session.own
        guard let questions = own?.questions ?? followed?.results?.questions,
              let allScores = followed?.results?.scores ?? own?.scores else {
            let isRefused = followed?.isUnavailable == true || followed?.areResultsUnavailable == true
            return isRefused ? .message("The results can't be opened right now.") : .loading
        }
        let playedIds = followed?.game?.playedIds ?? []
        let scores = TriviaText.scores(
            // Right after sending, the reply can know of someone the game doesn't list here yet.
            playedIds: playedIds + allScores.keys.filter { !playedIds.contains($0) }.sorted(),
            scores: allScores, name: name
        )
        let isFinished = followed?.game?.isFinished == true || own?.finished == true
        let played = TriviaText.played(scores.count)
        return .results(Results(
            notice: session.notice,
            own: own.map { "You got \(TriviaText.points($0.score))" },
            status: isFinished
                ? TriviaText.winnerText(scores) ?? TriviaText.nobodyPlayed
                : "\(played). The winner shows here when the game ends.",
            // Nobody has won yet while others can still play.
            scores: isFinished ? scores : scores.map {
                PlayerScore(id: $0.id, name: $0.name, score: $0.score, isWinner: false)
            },
            questions: questions.enumerated().map { index, question in
                let pick = own.flatMap { $0.picks.indices.contains(index) ? $0.picks[index] : nil }
                let isRight = pick.map { $0 == question.answer }
                return Results.Row(
                    question: question.text,
                    rightChoice: question.choices[question.answer],
                    isRight: isRight,
                    ownChoice: isRight == false
                        ? pick.flatMap { question.choices.indices.contains($0) ? question.choices[$0] : nil }
                        : nil
                )
            }
        ))
    }
}

/// Joining and sending answers. `GameRepository` in the app.
protocol GamePlaying: Sendable {
    /// Both throw a `GameFailure`.
    func join(chatId: String, gameId: String) async throws -> GameEntry
    func submit(chatId: String, gameId: String, answers: [Int]) async throws -> TriviaResult
}

/// Runs a `GameSession` against the server while the game screen is open. Answers that are
/// already being sent go through even if the screen is closed.
@MainActor
@Observable
final class GamePlay {
    let chatId: String
    let gameId: String
    private(set) var session = GameSession()
    @ObservationIgnored private let server: GamePlaying
    @ObservationIgnored private var cancelCard: (() -> Void)?
    @ObservationIgnored private var isLoadingOwnResult = false

    init(chatId: String, gameId: String, server: GamePlaying) {
        self.chatId = chatId
        self.gameId = gameId
        self.server = server
    }

    /// Follows the card itself: the thread stops listening while another chat is on top of it.
    /// - Parameter listen: Starts listening and returns how to stop. Reports nil for a message
    ///   that doesn't exist, which is normal just after starting a game.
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

    /// Takes a place. Only Play does this, so looking at a game leaves the places alone.
    func play() {
        guard session.phase == .ready else { return }
        session.startJoining()
        Task {
            do {
                session.entered(try await server.join(chatId: chatId, gameId: gameId))
            } catch {
                session.failed(Self.failure(error))
            }
        }
    }

    /// Gets the picks of someone who played before, which only the server has. The results show
    /// without them until then, or if it fails.
    func loadOwnResult() {
        guard session.phase == .ready, !isLoadingOwnResult else { return }
        isLoadingOwnResult = true
        Task {
            defer { isLoadingOwnResult = false }
            do {
                let entry = try await server.join(chatId: chatId, gameId: gameId)
                if case .result = entry, session.phase == .ready { session.entered(entry) }
            } catch {
                if Self.failure(error) == .refused(.deleted) { session.cardDeleted() }
            }
        }
    }

    func choose(_ index: Int) { session.choose(index) }

    func next() {
        session.next()
        if session.phase == .sending { send() }
    }

    func retrySending() {
        guard session.phase == .sending, session.errorText != nil else { return }
        session.retrySending()
        send()
    }

    private func send() {
        let answers = session.picks
        Task {
            do {
                session.sent(try await server.submit(chatId: chatId, gameId: gameId, answers: answers))
            } catch {
                session.failed(Self.failure(error))
            }
        }
    }

    private static func failure(_ error: Error) -> GameFailure { error as? GameFailure ?? .unknown }
}
