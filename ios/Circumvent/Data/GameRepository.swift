import Foundation
import FirebaseFirestore
import FirebaseFunctions

/// Games go through Cloud Functions, so nobody can see an answer before playing or change a
/// score. The app only reads what the rules allow.
final class GameRepository: GamePlaying, WordGuessPlaying, GemBlitzPlaying, WordHuntPlaying, LinksPlaying, SprintPlaying,
    SudokuPlaying, WordBombPlaying {
    struct StartRequest: Encodable, Sendable {
        let chatId: String
        let kind: String
        /// Only for Trivia.
        var level: TriviaLevel?

        init(chatId: String, kind: String, level: TriviaLevel? = nil) {
            self.chatId = chatId
            self.kind = kind
            self.level = level
        }

        init(chatId: String, mode: GameMode) {
            switch mode {
            case .trivia(let level): self.init(chatId: chatId, kind: GameCard.triviaKind, level: level)
            case .wordGuess: self.init(chatId: chatId, kind: GameCard.wordGuessKind)
            case .gemBlitz: self.init(chatId: chatId, kind: GameCard.gemBlitzKind)
            case .wordHunt: self.init(chatId: chatId, kind: GameCard.wordHuntKind)
            case .links: self.init(chatId: chatId, kind: GameCard.linksKind)
            case .sprint2048: self.init(chatId: chatId, kind: GameCard.sprint2048Kind)
            case .sudokuMini: self.init(chatId: chatId, kind: GameCard.sudokuMiniKind)
            case .wordBomb: self.init(chatId: chatId, kind: GameCard.wordBombKind)
            }
        }
    }

    struct GameRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
    }

    struct SubmitRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        let answers: [Int]
    }

    struct GuessRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        let guess: String
        let turn: Int
    }

    struct MovesRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        let moves: [Int]
        /// Only for the server's log: it works the score out itself.
        let score: Int
    }

    struct WordsRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        /// In the order they were found.
        let words: [String]
        /// Only for the server's log: it works the score out itself.
        let score: Int
    }

    struct LinksRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        let words: [String]
        let turn: Int
    }

    struct BoardRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        /// The 36 digits, row by row.
        let board: String
        let mistakes: Int
        let hints: Int
    }

    struct BombRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        let action: String
        var turn: Int?
        var word: String?

        init(chatId: String, gameId: String, action: BombAction) {
            self.chatId = chatId
            self.gameId = gameId
            switch action {
            case .join: self.action = "join"
            case .leave: self.action = "leave"
            case .start: self.action = "start"
            case .word(let turn, let word):
                self.action = "word"
                self.turn = turn
                self.word = word
            case .boom(let turn):
                self.action = "boom"
                self.turn = turn
            }
        }
    }

    struct StartReply: Decodable, Sendable {
        let gameId: String
        /// Only when the chat had its one game of that kind today, or is playing Word Bomb right now:
        /// `gameId` is that game, not a new one.
        var already: String?

        var today: TodaysGame? { already.flatMap(TodaysGame.init) }
    }

    struct SubmitReply: Decodable, Sendable {
        let result: TriviaResult
    }

    struct MovesReply: Decodable, Sendable {
        let result: GemBlitzResult
    }

    struct WordsReply: Decodable, Sendable {
        let result: WordHuntResult
    }

    struct SprintReply: Decodable, Sendable {
        let result: SprintResult
    }

    struct BoardReply: Decodable, Sendable {
        let result: SudokuResult
    }

    /// Starts a game, which posts its card. For every kind but Trivia it can be one the chat already has.
    func start(chatId: String, mode: GameMode) async throws -> StartReply {
        try await call("startGame", StartRequest(chatId: chatId, mode: mode))
    }

    func join(chatId: String, gameId: String) async throws -> GameEntry {
        try await call("joinGame", GameRequest(chatId: chatId, gameId: gameId))
    }

    func submit(chatId: String, gameId: String, answers: [Int]) async throws -> TriviaResult {
        let reply: SubmitReply = try await call(
            "submitGame", SubmitRequest(chatId: chatId, gameId: gameId, answers: answers)
        )
        return reply.result
    }

    func joinWordGuess(chatId: String, gameId: String) async throws -> WordGuessEntry {
        try await call("joinGame", GameRequest(chatId: chatId, gameId: gameId))
    }

    func guess(chatId: String, gameId: String, word: String, turn: Int) async throws -> WordGuessEntry {
        try await call("guessWord", GuessRequest(chatId: chatId, gameId: gameId, guess: word, turn: turn))
    }

    func joinGemBlitz(chatId: String, gameId: String) async throws -> GemBlitzEntry {
        try await call("joinGame", GameRequest(chatId: chatId, gameId: gameId))
    }

    func submitGemBlitz(chatId: String, gameId: String, moves: [Int], score: Int) async throws -> GemBlitzResult {
        let reply: MovesReply = try await call(
            "submitGame", MovesRequest(chatId: chatId, gameId: gameId, moves: moves, score: score)
        )
        return reply.result
    }

    func joinWordHunt(chatId: String, gameId: String) async throws -> WordHuntEntry {
        try await call("joinGame", GameRequest(chatId: chatId, gameId: gameId))
    }

    func submitWordHunt(chatId: String, gameId: String, words: [String], score: Int) async throws -> WordHuntResult {
        let reply: WordsReply = try await call(
            "submitGame", WordsRequest(chatId: chatId, gameId: gameId, words: words, score: score)
        )
        return reply.result
    }

    func joinLinks(chatId: String, gameId: String) async throws -> LinksEntry {
        try await call("joinGame", GameRequest(chatId: chatId, gameId: gameId))
    }

    func guessLinks(chatId: String, gameId: String, words: [String], turn: Int) async throws -> LinksEntry {
        try await call("guessLinks", LinksRequest(chatId: chatId, gameId: gameId, words: words, turn: turn))
    }

    func joinSprint(chatId: String, gameId: String) async throws -> SprintEntry {
        try await call("joinGame", GameRequest(chatId: chatId, gameId: gameId))
    }

    func submitSprint(chatId: String, gameId: String, moves: [Int], score: Int) async throws -> SprintResult {
        let reply: SprintReply = try await call(
            "submitGame", MovesRequest(chatId: chatId, gameId: gameId, moves: moves, score: score)
        )
        return reply.result
    }

    func joinSudoku(chatId: String, gameId: String) async throws -> SudokuEntry {
        try await call("joinGame", GameRequest(chatId: chatId, gameId: gameId))
    }

    func submitSudoku(chatId: String, gameId: String, board: [Int], mistakes: Int, hints: Int) async throws -> SudokuResult {
        let reply: BoardReply = try await call(
            "submitGame",
            BoardRequest(
                chatId: chatId, gameId: gameId, board: board.map(String.init).joined(), mistakes: mistakes, hints: hints
            )
        )
        return reply.result
    }

    func playWordBomb(chatId: String, gameId: String, action: BombAction) async throws -> BombReply {
        try await call("playWordBomb", BombRequest(chatId: chatId, gameId: gameId, action: action))
    }

    private func call<Request: Encodable & Sendable, Reply: Decodable & Sendable>(
        _ name: String, _ request: Request
    ) async throws -> Reply {
        do {
            return try await Functions.functions()
                .httpsCallable(name, requestAs: Request.self, responseAs: Reply.self)
                .call(request)
        } catch {
            throw GameFailure(error)
        }
    }

    // MARK: Listening

    private func gameRef(chatId: String, gameId: String) -> DocumentReference {
        Firestore.firestore().collection("chats").document(chatId).collection("games").document(gameId)
    }

    func listenToGame(chatId: String, gameId: String, onChange: @escaping (TriviaGame?) -> Void) -> () -> Void {
        listen(to: gameRef(chatId: chatId, gameId: gameId), map: TriviaGame.init(data:), onChange: onChange)
    }

    func listenToResults(chatId: String, gameId: String, onChange: @escaping (GameResults?) -> Void) -> () -> Void {
        listen(
            to: gameRef(chatId: chatId, gameId: gameId).collection("results").document("current"),
            map: GameResults.init(data:), onChange: onChange
        )
    }

    /// Whether Trivia can be played, now and after every change. False while that isn't known.
    func triviaReadiness() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let stop = listen(
                to: Firestore.firestore().collection("gameStatus").document("trivia"),
                map: TriviaStatus.init(data:)
            ) { continuation.yield($0?.isReady == true) }
            continuation.onTermination = { _ in stop() }
        }
    }

    private func listen<Value>(
        to ref: DocumentReference, map: @escaping ([String: Any]) -> Value?, onChange: @escaping (Value?) -> Void
    ) -> () -> Void {
        // Metadata changes too, so "not on this phone" is followed by what the server says.
        let listener = ref.addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
            if let snapshot, !snapshot.exists, snapshot.metadata.isFromCache { return }
            onChange(snapshot?.data().flatMap(map))
        }
        return { listener.remove() }
    }
}

extension GameFailure {
    /// From an error of the Functions SDK or the system.
    init(_ error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain {
            self = .offline
            return
        }
        guard error.domain == FunctionsErrorDomain, let code = FunctionsErrorCode(rawValue: error.code) else {
            self = .unknown
            return
        }
        let details = error.userInfo[FunctionsErrorDetailsKey] as? [String: Any]
        if let reason = (details?["reason"] as? String).flatMap(Reason.init) {
            self = .refused(reason)
            return
        }
        switch code {
        // The functions never say this themselves: they aren't deployed yet.
        case .notFound: self = .refused(.notReady)
        case .unavailable, .deadlineExceeded: self = .offline
        case .unauthenticated: self = .signedOut
        case .permissionDenied: self = .notAMember
        case .failedPrecondition, .invalidArgument, .resourceExhausted: self = .server(error.localizedDescription)
        default: self = .unknown
        }
    }
}
