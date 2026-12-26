import Foundation
import FirebaseFirestore
import FirebaseFunctions

/// Games go through Cloud Functions, so nobody can see an answer before playing or change a
/// score. The app only reads what the rules allow.
final class GameRepository: GamePlaying, WordGuessPlaying, GemBlitzPlaying, WordHuntPlaying, LinksPlaying, SprintPlaying,
    SudokuPlaying, WordBombPlaying, QuickDrawPlaying, GameRematching, VoiceSignaling {
    struct StartRequest: Encodable, Sendable {
        let chatId: String
        let kind: String
        /// Only for Trivia.
        var level: TriviaLevel?
        /// Only for Play Again: the game that is over.
        var rematchOf: String?

        init(chatId: String, kind: String, level: TriviaLevel? = nil) {
            self.chatId = chatId
            self.kind = kind
            self.level = level
        }

        init(chatId: String, mode: GameMode, rematchOf: String? = nil) {
            switch mode {
            case .trivia(let level): self.init(chatId: chatId, kind: GameCard.triviaKind, level: level)
            case .wordGuess: self.init(chatId: chatId, kind: GameCard.wordGuessKind)
            case .gemBlitz: self.init(chatId: chatId, kind: GameCard.gemBlitzKind)
            case .wordHunt: self.init(chatId: chatId, kind: GameCard.wordHuntKind)
            case .links: self.init(chatId: chatId, kind: GameCard.linksKind)
            case .sprint2048: self.init(chatId: chatId, kind: GameCard.sprint2048Kind)
            case .sudokuMini: self.init(chatId: chatId, kind: GameCard.sudokuMiniKind)
            case .wordBomb: self.init(chatId: chatId, kind: GameCard.wordBombKind)
            case .quickDraw: self.init(chatId: chatId, kind: GameCard.quickDrawKind)
            }
            self.rematchOf = rematchOf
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
        /// This app has the button for the host of a live game.
        var lobby: Bool?

        init(chatId: String, gameId: String, action: BombAction) {
            self.chatId = chatId
            self.gameId = gameId
            switch action {
            case .join:
                self.action = "join"
                lobby = true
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

    struct DrawRequest: Encodable, Sendable {
        let chatId: String
        let gameId: String
        let action: String
        var round: Int?
        var guess: String?
        /// As in `BombRequest`.
        var lobby: Bool?

        init(chatId: String, gameId: String, action: DrawAction) {
            self.chatId = chatId
            self.gameId = gameId
            switch action {
            case .join:
                self.action = "join"
                lobby = true
            case .start:
                self.action = "start"
                lobby = true
            case .next:
                self.action = "next"
                lobby = true
            case .leave: self.action = "leave"
            case .guess(let round, let text):
                self.action = "guess"
                self.round = round
                guess = text
            }
        }
    }

    struct StartReply: Decodable, Sendable {
        let gameId: String
        /// Only when the chat had its one game of that kind today, or is playing Word Bomb or Quick Draw right now:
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

    func playAgain(chatId: String, mode: GameMode, after gameId: String) async throws -> StartReply {
        try await call("startGame", StartRequest(chatId: chatId, mode: mode, rematchOf: gameId))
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

    func playQuickDraw(chatId: String, gameId: String, action: DrawAction) async throws -> DrawReply {
        try await call("playQuickDraw", DrawRequest(chatId: chatId, gameId: gameId, action: action))
    }

    func strokes(chatId: String, gameId: String, round: Int) -> AsyncStream<[StrokePart]> {
        ofRound(round, in: gameRef(chatId: chatId, gameId: gameId).collection("strokes")) { StrokePart(data: $0.data()) }
            sortedBy: { StrokePart.isEarlier($0, $1) }
    }

    func wrongGuesses(chatId: String, gameId: String, round: Int) -> AsyncStream<[WrongGuess]> {
        ofRound(round, in: gameRef(chatId: chatId, gameId: gameId).collection("guesses")) {
            WrongGuess(id: $0.documentID, data: $0.data())
        } sortedBy: { WrongGuess.isEarlier($0, $1) }
    }

    func drafts(chatId: String, gameId: String, round: Int) -> AsyncStream<[GuessDraft]> {
        ofRound(round, in: gameRef(chatId: chatId, gameId: gameId).collection("drafts")) {
            GuessDraft(uid: $0.documentID, data: $0.data())
        } sortedBy: { $0.uid < $1.uid }
    }

    /// Ends when it can't be read.
    private func ofRound<Value: Sendable>(
        _ round: Int, in collection: CollectionReference, map: @escaping (QueryDocumentSnapshot) -> Value?,
        sortedBy isEarlier: @escaping (Value, Value) -> Bool
    ) -> AsyncStream<[Value]> {
        AsyncStream { continuation in
            // Metadata changes too, so "nothing on this phone" is followed by what the server says.
            let listener = collection.whereField("round", isEqualTo: round)
                .addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
                    guard let snapshot else { return continuation.finish() }
                    if snapshot.isEmpty, snapshot.metadata.isFromCache { return }
                    continuation.yield(snapshot.documents.compactMap(map).sorted(by: isEarlier))
                }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func sendStroke(chatId: String, gameId: String, part: StrokePart) {
        gameRef(chatId: chatId, gameId: gameId).collection("strokes").document(part.id).setData(part.data)
    }

    func eraseStrokes(chatId: String, gameId: String, parts: [StrokePart]) {
        let strokes = gameRef(chatId: chatId, gameId: gameId).collection("strokes")
        // Firestore takes 500 changes in one batch.
        for start in stride(from: 0, to: parts.count, by: 400) {
            let batch = Firestore.firestore().batch()
            parts[start..<min(start + 400, parts.count)].forEach { batch.deleteDocument(strokes.document($0.id)) }
            batch.commit()
        }
    }

    func setDraft(chatId: String, gameId: String, uid: String, round: Int, text: String?) {
        let draft = gameRef(chatId: chatId, gameId: gameId).collection("drafts").document(uid)
        if let text { draft.setData(GuessDraft.data(round: round, text: text)) } else { draft.delete() }
    }

    func setWatching(
        chatId: String, gameId: String, uid: String, isWatching: Bool, done: @escaping @MainActor @Sendable () -> Void
    ) {
        let watching = gameRef(chatId: chatId, gameId: gameId).collection("watching").document(uid)
        // Firestore calls this on the main thread.
        let completion: (Error?) -> Void = { _ in MainActor.assumeIsolated { done() } }
        if isWatching {
            watching.setData(["at": FieldValue.serverTimestamp()], completion: completion)
        } else {
            watching.delete(completion: completion)
        }
    }

    // MARK: Voice chat

    func voiceMembers(chatId: String, gameId: String) -> AsyncStream<[VoiceMember]> {
        AsyncStream { continuation in
            let listener = gameRef(chatId: chatId, gameId: gameId).collection("voice").addSnapshotListener { snapshot, _ in
                guard let snapshot else { return continuation.finish() }
                continuation.yield(snapshot.documents.compactMap { VoiceMember(uid: $0.documentID, data: $0.data()) })
            }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    func voiceSignals(chatId: String, gameId: String, to uid: String) -> AsyncStream<[VoiceSignal]> {
        AsyncStream { continuation in
            let listener = gameRef(chatId: chatId, gameId: gameId).collection("voiceSignals").whereField("to", isEqualTo: uid)
                .addSnapshotListener { snapshot, _ in
                    guard let snapshot else { return continuation.finish() }
                    let new = snapshot.documentChanges.filter { $0.type == .added }.map(\.document)
                    guard !new.isEmpty else { return }
                    func time(_ document: QueryDocumentSnapshot) -> Date {
                        (document.get("createdAt") as? Timestamp)?.dateValue() ?? .distantFuture
                    }
                    continuation.yield(new.sorted { time($0) < time($1) }.compactMap { VoiceSignal(data: $0.data()) })
                    new.forEach { $0.reference.delete() }
                }
            continuation.onTermination = { _ in listener.remove() }
        }
    }

    private func voiceRef(chatId: String, gameId: String, uid: String) -> DocumentReference {
        gameRef(chatId: chatId, gameId: gameId).collection("voice").document(uid)
    }

    func joinVoice(chatId: String, gameId: String, uid: String, session: String, isMuted: Bool) {
        voiceRef(chatId: chatId, gameId: gameId, uid: uid).setData([
            "session": session, "muted": isMuted,
            "joinedAt": FieldValue.serverTimestamp(), "at": FieldValue.serverTimestamp(),
        ])
    }

    func stayInVoice(chatId: String, gameId: String, uid: String, isMuted: Bool) {
        voiceRef(chatId: chatId, gameId: gameId, uid: uid)
            .updateData(["muted": isMuted, "at": FieldValue.serverTimestamp()])
    }

    func leaveVoice(chatId: String, gameId: String, uid: String, done: @escaping @MainActor @Sendable () -> Void) {
        // Firestore calls this on the main thread.
        voiceRef(chatId: chatId, gameId: gameId, uid: uid).delete { _ in MainActor.assumeIsolated { done() } }
    }

    func sendVoiceSignal(chatId: String, gameId: String, signal: VoiceSignal) {
        var data = signal.data
        data["createdAt"] = FieldValue.serverTimestamp()
        gameRef(chatId: chatId, gameId: gameId).collection("voiceSignals").addDocument(data: data)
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
