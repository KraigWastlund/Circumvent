import XCTest
@testable import Circumvent

final class QuickDrawTests: XCTestCase {
    private struct NotShown: Error {}

    /// The examples the functions are tested against too.
    private static func contract() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(all["quickDraw"] as? [String: Any])
    }

    private func example(_ path: String...) throws -> [String: Any] {
        try path.reduce(try Self.contract()) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
    }

    private func encoded(_ value: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    private func decoded<Value: Decodable>(_ type: Value.Type, _ example: [String: Any]) throws -> Value {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: example))
    }

    /// A game as Firestore gives it, with a real time.
    private func game(_ key: String) throws -> TriviaGame {
        var data = try example(key)
        var live = try XCTUnwrap(data["live"] as? [String: Any])
        if live["endsAt"] != nil { live["endsAt"] = Date(timeIntervalSince1970: 1_000) }
        data["live"] = live
        return try XCTUnwrap(TriviaGame(data: data))
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .quickDraw)),
            try example("startGame", "request") as NSDictionary
        )
        let actions: [(String, DrawAction)] = [
            ("join", .join), ("next", .next), ("start", .start), ("leave", .leave), ("guess", .guess(round: 3, text: "Hotdog")),
        ]
        for (name, action) in actions {
            XCTAssertEqual(
                try encoded(GameRepository.DrawRequest(chatId: "chat1", gameId: "game1", action: action)),
                try example(name, "request") as NSDictionary
            )
        }
    }

    func testDecodesReplies() throws {
        let now = 1_767_268_800_000
        XCTAssertEqual(
            try decoded(GameRepository.StartReply.self, example("startGame", "replyWhenStarted")).today, .started
        )
        XCTAssertEqual(try decoded(DrawReply.self, example("join", "reply")), DrawReply(now: now, round: 3))
        XCTAssertEqual(
            try decoded(DrawReply.self, example("join", "replyToDrawer")), DrawReply(now: now, round: 3, word: "hot dog")
        )
        XCTAssertEqual(try decoded(DrawReply.self, example("guess", "replyWhenRight")).correct, true)
        XCTAssertEqual(try decoded(DrawReply.self, example("guess", "replyWhenWrong")).correct, false)
        XCTAssertNil(try decoded(DrawReply.self, example("guess", "replyWhenOver")).correct)
    }

    func testDecodesTheGame() throws {
        XCTAssertEqual(TriviaGame(data: try example("newGame")), TriviaGame(live: DrawLive()))
        var broken = try example("newGame")
        broken["live"] = nil
        XCTAssertNil(TriviaGame(data: broken))

        let lobby = try XCTUnwrap(game("lobbyGame").live)
        XCTAssertEqual(lobby, DrawLive(lobby: DrawLobby(host: "ann", here: ["ann", "ben"])))
        XCTAssertTrue(lobby.isLobby)
        var nobody = try example("newGame")
        nobody["live"] = [
            "phase": "waiting", "round": 0, "rounds": 10, "scores": [String: Int](),
            "lobby": ["host": NSNull(), "here": ["ann"], "hosts": [String]()] as [String: Any],
        ] as [String: Any]
        XCTAssertEqual(TriviaGame(data: nobody)?.live?.lobby, DrawLobby(host: nil, here: ["ann"]))

        let drawing = try XCTUnwrap(game("drawingGame").live)
        XCTAssertFalse(drawing.isLobby)
        XCTAssertEqual(drawing, DrawLive(
            phase: .drawing, round: 3, rounds: 10, scores: ["ann": 130, "ben": 80], drawerId: "ben",
            endsAt: 1_000_000, lengths: [3, 3]
        ))
        XCTAssertTrue(drawing.isDrawn(by: "ben"))
        XCTAssertFalse(drawing.isDrawn(by: "ann"))
        let reveal = try XCTUnwrap(game("revealGame").live)
        XCTAssertEqual(reveal.word, "hot dog")
        XCTAssertEqual(reveal.winnerId, "ann")
        XCTAssertEqual(reveal.points, ["ann": 100, "ben": 40])
        // Everything is in the game, so nothing listens for results.
        XCTAssertFalse(FollowedGame(game: try game("finishedGame")).canReadResults("ann"))
    }

    func testStrokesAreStoredAsAgreed() throws {
        let stored = try example("stroke", "data")
        let part = try XCTUnwrap(StrokePart(data: stored))
        XCTAssertEqual(part.id, try example("stroke")["id"] as? String)
        XCTAssertEqual(part.data as NSDictionary, stored as NSDictionary)
        XCTAssertEqual(part.color, .blue)
        for (key, value) in [("color", "pink"), ("points", [1]), ("points", [1, 2, 3]), ("points", [1, 1_001])] as [(String, Any)] {
            var broken = stored
            broken[key] = value
            XCTAssertNil(StrokePart(data: broken), "\(key) \(value)")
        }
        let eraser = try example("eraserStroke", "data")
        let erased = try XCTUnwrap(StrokePart(data: eraser))
        XCTAssertEqual(erased, StrokePart(round: 3, stroke: 1, part: 0, color: .eraser, points: [120, 340]))
        XCTAssertEqual(erased.data as NSDictionary, eraser as NSDictionary)
        XCTAssertFalse(DrawColor.pens.contains(.eraser))
        XCTAssertEqual(DrawColor.pens.count, 8)
        let earlier = StrokePart(round: 3, stroke: 0, part: 0, color: .red, points: [1, 1])
        XCTAssertTrue(StrokePart.isEarlier(earlier, part))
    }

    func testDraftsAreWhatTheRulesExpect() throws {
        let data = try example("draft", "data")
        XCTAssertEqual(GuessDraft.data(round: 3, text: "saus") as NSDictionary, data as NSDictionary)
        XCTAssertEqual(GuessDraft(uid: "ann", data: data), GuessDraft(uid: "ann", text: "saus"))
        XCTAssertNil(GuessDraft(uid: "ann", data: ["round": 3, "text": " "]))
        XCTAssertNil(GuessDraft(uid: "ann", data: ["round": 3]))
    }

    func testDecodesAWrongGuess() throws {
        var data = try example("wrongGuess")
        data["createdAt"] = Date(timeIntervalSince1970: 2)
        let guess = WrongGuess(id: "g", data: data)
        XCTAssertEqual(guess, WrongGuess(id: "g", uid: "ann", text: "sausage", at: 2_000))
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .quickDraw(gameId: "game1"))
        XCTAssertEqual(message.gameId, "game1")
        XCTAssertEqual(MessageHelpers.previewText(for: message), try Self.contract()["chatPreview"] as? String)
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
        XCTAssertTrue(GameMode.quickDraw.coversScreen)
    }

    // MARK: What it says

    private func content(
        _ game: TriviaGame, uid: String = "ann", session: QuickDrawSession = QuickDrawSession(isJoined: true)
    ) -> QuickDrawContent {
        QuickDrawContent(session: session, followed: FollowedGame(game: game), uid: uid) { names[$0] }
    }

    private func shownRound(
        _ game: TriviaGame, uid: String = "ann", session: QuickDrawSession = QuickDrawSession(isJoined: true)
    ) throws -> QuickDrawContent.Round {
        guard case .round(let round) = content(game, uid: uid, session: session) else { throw NotShown() }
        return round
    }

    func testOnlyTheDrawerSeesTheWord() throws {
        let game = try game("drawingGame")
        let ann = try shownRound(game)
        XCTAssertEqual(ann.role, .guesser)
        XCTAssertEqual(ann.round, "Round 3 of 10")
        XCTAssertEqual(ann.title, "Ben is drawing")
        XCTAssertEqual(ann.detail, "_ _ _   _ _ _")
        XCTAssertEqual(ann.spokenDetail, "2 words: 3 and 3 letters")
        XCTAssertEqual(QuickDrawText.spokenBlanks([5]), "5 letters")

        var session = QuickDrawSession(isJoined: true)
        XCTAssertEqual(try shownRound(game, uid: "ben", session: session).title, "Your turn to draw!")
        session.word = .init(round: 2, text: "banana")
        XCTAssertEqual(try shownRound(game, uid: "ben", session: session).title, "Your turn to draw!")
        session.word = .init(round: 3, text: "hot dog")
        let ben = try shownRound(game, uid: "ben", session: session)
        XCTAssertEqual(ben.role, .drawer)
        XCTAssertEqual(ben.title, "Draw “hot dog”")
        XCTAssertNil(ben.detail)
    }

    func testTheRevealSaysWhoGuessedIt() throws {
        var game = try game("revealGame")
        let ann = try shownRound(game)
        XCTAssertEqual(ann.title, "It was “hot dog”")
        XCTAssertEqual(ann.detail, "You guessed it!")
        XCTAssertTrue(ann.didWell)
        XCTAssertEqual(ann.scores.map(\.detail), ["+100", "+40"])
        XCTAssertEqual(ann.scores.map(\.isWinner), [false, false])
        XCTAssertEqual(ann.scores.first?.spoken, "230 points, 100 more")
        XCTAssertEqual(try shownRound(game, uid: "ben").detail, "Ann guessed it")
        game.live?.winnerId = nil
        game.live?.points = [:]
        XCTAssertEqual(try shownRound(game).detail, "Nobody guessed it")
        XCTAssertFalse(try shownRound(game).didWell)
    }

    func testGuessesAndStrokesOfAnotherRoundAreNotShown() throws {
        let game = try game("drawingGame")
        let part = StrokePart(round: 3, stroke: 0, part: 0, color: .red, points: [1, 1])
        var session = QuickDrawSession(isJoined: true)
        session.canvas = DrawCanvas(round: 3, parts: [part])
        session.guesses = (1...4).map { WrongGuess(id: "\($0)", uid: $0 == 4 ? "ann" : "cat", text: "guess \($0)") }
        let shown = try shownRound(game, session: session)
        XCTAssertEqual(shown.guesses, ["Cat: guess 2", "Cat: guess 3", "You: guess 4"])
        XCTAssertEqual(shown.parts, [part])
        XCTAssertTrue(shown.canErase)
        session.canvas.round = 2
        XCTAssertEqual(try shownRound(game, session: session).guesses, [])
        XCTAssertEqual(try shownRound(game, session: session).parts, [])
    }

    func testOnlyWhoeverDrawsSeesPills() throws {
        var game = try game("drawingGame")
        game.playerIds = ["ben", "cat", "ann"]
        var session = QuickDrawSession(isJoined: true)
        session.canvas.round = 3
        session.drafts = [GuessDraft(uid: "ann", text: "ho"), GuessDraft(uid: "cat", text: "boat")]
        XCTAssertNil(try shownRound(game, session: session).pills)
        func pills() throws -> [GuessPill]? { try shownRound(game, uid: "ben", session: session).pills }
        let ann = GuessPill(id: "ann", name: "Ann", text: "ho", state: .typing)
        XCTAssertEqual(try pills(), [GuessPill(id: "cat", name: "Cat", text: "boat", state: .typing), ann])
        // Judged, with the draft still there: the same pill, in another color.
        session.guesses = [WrongGuess(id: "a", uid: "cat", text: "boat")]
        XCTAssertEqual(try pills(), [ann, GuessPill(id: "cat", name: "Cat", text: "boat", state: .wrong)])
        let old = GuessPill(id: "guess a", name: "Cat", text: "boat", state: .wrong)
        session.drafts = [GuessDraft(uid: "cat", text: "s")]
        XCTAssertEqual(try pills(), [GuessPill(id: "cat", name: "Cat", text: "s", state: .typing), old])
        game.live?.phase = .reveal
        game.live?.word = "hot dog"
        game.live?.winnerId = "cat"
        XCTAssertEqual(try pills(), [GuessPill(id: "cat", name: "Cat", text: "hot dog", state: .right), old])
        XCTAssertNil(try shownRound(game, session: session).pills)
        session.canvas.round = 2
        game.live?.phase = .drawing
        XCTAssertEqual(try pills(), [])
    }

    func testBeforeAndAfterTheGame() throws {
        let new = TriviaGame(live: DrawLive())
        XCTAssertEqual(content(new, session: QuickDrawSession()), .loading)
        XCTAssertEqual(content(new), .waiting(.init(round: nil, scores: [], problem: nil)))
        XCTAssertEqual(content(new, session: QuickDrawSession(problem: "No")), .message("No"))
        XCTAssertEqual(content(new, session: QuickDrawSession(refusal: "Full")), .message("Full"))
        XCTAssertEqual(
            content(new, session: QuickDrawSession(isDeleted: true)), .message(GameFailure.refused(.deleted).message)
        )
        guard case .ended(let status, let scores) = content(try game("finishedGame"), session: QuickDrawSession()) else {
            return XCTFail("Not over")
        }
        XCTAssertEqual(status, try example("resultTexts")["one"] as? String)
        XCTAssertEqual(scores.map(\.isWinner), [true, false])
    }

    func testTheHostStartsTheGame() throws {
        func waiting(
            _ live: DrawLive, uid: String = "ann", session: QuickDrawSession = QuickDrawSession(isJoined: true)
        ) throws -> QuickDrawContent.Waiting {
            guard case .waiting(let waiting) = content(TriviaGame(live: live), uid: uid, session: session) else {
                throw NotShown()
            }
            return waiting
        }
        let alone = try waiting(DrawLive(lobby: DrawLobby(host: "ann", here: ["ann"])))
        XCTAssertTrue(alone.isHost)
        XCTAssertFalse(alone.canStart)
        XCTAssertEqual(alone.hint, "Waiting for someone else to open the game…")

        let both = DrawLive(lobby: DrawLobby(host: "ann", here: ["ann", "ben"]))
        let host = try waiting(both)
        XCTAssertTrue(host.canStart)
        XCTAssertEqual(host.hint, "Tap Play when everyone is here.")
        XCTAssertEqual(host.people.map(\.name), ["You", "Ben"])
        let starting = try waiting(both, session: QuickDrawSession(isJoined: true, isStarting: true))
        XCTAssertFalse(starting.canStart)
        XCTAssertTrue(starting.isStarting)
        let other = try waiting(both, uid: "ben")
        XCTAssertFalse(other.isHost)
        XCTAssertFalse(other.canStart)
        XCTAssertEqual(other.hint, "Waiting for Ann to start…")

        // With only older apps it begins by itself, as it does after a break.
        let old = try waiting(DrawLive(lobby: DrawLobby(host: nil, here: ["ann"])))
        XCTAssertNil(old.hint)
        XCTAssertFalse(old.isHost)
        XCTAssertNil(try waiting(DrawLive(round: 2)).hint)
    }

    func testResultsUseTheWordsOfTheNotification() throws {
        let texts = try example("resultTexts")
        func result(_ scores: [String: Int]) -> String {
            QuickDrawText.result(QuickDrawText.scores(playedIds: ["ann", "ben"], scores: scores) { names[$0] })
        }
        XCTAssertEqual(result(["ann": 620, "ben": 410]), texts["one"] as? String)
        XCTAssertEqual(result(["ann": 620, "ben": 620]), texts["two"] as? String)
        XCTAssertEqual(result([:]), texts["none"] as? String)
        XCTAssertEqual(QuickDrawText.result([]), TriviaText.nobodyPlayed)
    }

    func testTheCard() throws {
        func card(_ game: TriviaGame, uid: String = "ann") -> GameCardState {
            GameCardState(FollowedGame(game: game), mode: .quickDraw, uid: uid) { names[$0] }
        }
        XCTAssertEqual(
            card(TriviaGame(live: DrawLive())), GameCardState(status: "Draw and guess together, live", action: "Join")
        )
        var game = try game("drawingGame")
        XCTAssertEqual(card(game), GameCardState(status: "Round 3 of 10", action: "Join"))
        game.playerIds = (1...TriviaGame.maxPlayers).map { "p\($0)" }
        XCTAssertEqual(card(game), GameCardState(status: "Round 3 of 10. This game is full."))
        let ended = card(try self.game("finishedGame"))
        XCTAssertEqual(ended.status, "Ann won Doodle Guess with 620 points")
        XCTAssertEqual(ended.action, GameCardState.seeResults)
        XCTAssertEqual(ended.scores.map(\.text), ["620", "410"])
    }

    @MainActor
    func testPlacesOnTheCanvas() {
        let size = CGSize(width: 200, height: 400)
        func place(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let at = PenSurface.Surface.place(CGPoint(x: x, y: y), in: size)
            return [at.x, at.y]
        }
        XCTAssertEqual(place(100, 100), [500, 250])
        XCTAssertEqual(place(-5, 500), [0, 1_000])
        XCTAssertEqual(PenSurface.Surface.place(.zero, in: .zero).x, 0)
    }
}

/// A server whose clock is a day ahead of the device's.
private let serverAhead = 86_400_000

@MainActor
private final class FakeDrawServer: QuickDrawPlaying {
    var game = TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann", "ben"], live: DrawLive()) {
        didSet { onChange?(game) }
    }
    var onChange: ((TriviaGame) -> Void)?
    var asked: [DrawAction] = []
    var failure: GameFailure?
    var word: String?
    var correct: Bool?
    var delay = 0
    var sent: [StrokePart] = []
    var erased: [String] = []
    var said: [Bool] = []
    /// What each round's canvas has when it is opened.
    var stored: [StrokePart] = []
    var strokeStreams: [AsyncStream<[StrokePart]>.Continuation] = []
    var guessStreams: [AsyncStream<[WrongGuess]>.Continuation] = []
    var draftStreams: [AsyncStream<[GuessDraft]>.Continuation] = []
    /// What this person's typing sent; nil for deleting it.
    var drafts: [String?] = []

    static var now: Int { ServerClock.uptime() + serverAhead }

    func draw(_ uid: String, round: Int = 1, for length: Int = 40_000) {
        game.live = DrawLive(phase: .drawing, round: round, drawerId: uid, endsAt: Self.now + length, lengths: [3])
    }

    func count(_ action: DrawAction) -> Int { asked.filter { $0 == action }.count }

    func playQuickDraw(chatId: String, gameId: String, action: DrawAction) async throws -> DrawReply {
        asked.append(action)
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        if let failure { throw failure }
        let live = game.live!
        return DrawReply(now: Self.now, round: live.round, word: live.isDrawn(by: "ann") ? word : nil, correct: correct)
    }

    nonisolated func strokes(chatId: String, gameId: String, round: Int) -> AsyncStream<[StrokePart]> {
        MainActor.assumeIsolated {
            let (stream, continuation) = AsyncStream<[StrokePart]>.makeStream()
            strokeStreams.append(continuation)
            continuation.yield(stored)
            return stream
        }
    }

    nonisolated func wrongGuesses(chatId: String, gameId: String, round: Int) -> AsyncStream<[WrongGuess]> {
        MainActor.assumeIsolated {
            let (stream, continuation) = AsyncStream<[WrongGuess]>.makeStream()
            guessStreams.append(continuation)
            return stream
        }
    }

    nonisolated func drafts(chatId: String, gameId: String, round: Int) -> AsyncStream<[GuessDraft]> {
        MainActor.assumeIsolated {
            let (stream, continuation) = AsyncStream<[GuessDraft]>.makeStream()
            draftStreams.append(continuation)
            return stream
        }
    }

    nonisolated func setDraft(chatId: String, gameId: String, uid: String, round: Int, text: String?) {
        MainActor.assumeIsolated { drafts.append(text) }
    }

    nonisolated func sendStroke(chatId: String, gameId: String, part: StrokePart) {
        MainActor.assumeIsolated { sent.append(part) }
    }

    nonisolated func eraseStrokes(chatId: String, gameId: String, parts: [StrokePart]) {
        MainActor.assumeIsolated { erased += parts.map(\.id) }
    }

    nonisolated func setWatching(
        chatId: String, gameId: String, uid: String, isWatching: Bool, done: @escaping @MainActor @Sendable () -> Void
    ) {
        MainActor.assumeIsolated {
            said.append(isWatching)
            done()
        }
    }
}

@MainActor
final class QuickDrawPlayTests: XCTestCase {
    private let server = FakeDrawServer()

    private func open(_ timing: QuickDrawPlay.Timing = .init(part: 60_000, retry: 40, nextDevice: 5)) -> QuickDrawPlay {
        let play = QuickDrawPlay(
            chatId: "chat1", gameId: "game1", uid: "ann", server: server, timing: timing, deviceTime: 0
        )
        server.onChange = { [weak play] in play?.changed($0) }
        play.changed(server.game)
        return play
    }

    /// Joined, with this person drawing on a canvas that has loaded.
    private func openDrawing(_ timing: QuickDrawPlay.Timing = .init(part: 60_000, retry: 40, nextDevice: 5)) async -> QuickDrawPlay {
        server.word = "cat"
        server.draw("ann")
        let play = open(timing)
        play.setHere(true)
        await wait { play.session.canvas.isLoaded }
        return play
    }

    private func wait(_ what: String = "", until condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), what)
    }

    private func settle(_ milliseconds: Int = 60) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    func testOpeningJoinsAndClosingLeaves() async {
        let play = open()
        await settle()
        XCTAssertEqual(server.asked, [])
        play.setHere(true)
        await wait { play.session.isJoined }
        await settle(10)
        XCTAssertEqual(server.asked, [.join])
        XCTAssertEqual(server.said, [true])
        var isDone = false
        play.setHere(false) { isDone = true }
        XCTAssertEqual(server.said, [true, false])
        XCTAssertFalse(play.session.isJoined)
        await wait { isDone }
        play.setHere(true)
        await wait { play.session.isJoined }
        XCTAssertEqual(server.asked, [.join, .leave, .join])
        server.draw("ben")
        isDone = false
        play.setHere(false) { isDone = true }
        // Once it has begun there is no lobby to leave.
        XCTAssertTrue(isDone)
        await settle(20)
        XCTAssertEqual(server.count(.leave), 1)
    }

    func testComingBackWaitsUntilLeavingIsDone() async {
        let play = open()
        play.setHere(true)
        await wait { play.session.isJoined }
        server.delay = 60
        play.setHere(false)
        play.setHere(true)
        await settle(20)
        XCTAssertEqual(server.asked, [.join, .leave])
        await wait { play.session.isJoined }
        XCTAssertEqual(server.asked, [.join, .leave, .join])
        play.setHere(false)
    }

    func testTheHostStartsOnce() async {
        let play = open()
        play.start()
        play.setHere(true)
        await wait { play.session.isJoined }
        server.delay = 20
        play.start()
        play.start()
        XCTAssertTrue(play.session.isStarting)
        await wait { !play.session.isStarting }
        XCTAssertEqual(server.count(.start), 1)
        server.failure = .refused(.notHost)
        play.start()
        await wait { !play.session.isStarting }
        XCTAssertEqual(play.session.problem, "Only the host can start the game.")
        server.failure = nil
        server.draw("ben")
        play.start()
        XCTAssertFalse(play.session.isStarting)
        XCTAssertEqual(server.count(.start), 2)
        play.setHere(false)
    }

    func testSaysItIsStillInTheLobby() async {
        let play = open(.init(watching: 30, part: 60_000, retry: 40, nextDevice: 5))
        play.setHere(true)
        await wait { self.server.count(.next) >= 2 }
        play.setHere(false)
        await settle()
        let count = server.count(.next)
        await settle(100)
        XCTAssertEqual(server.count(.next), count)
    }

    func testClosingWhileJoiningLeaves() async {
        server.delay = 30
        let play = open()
        play.setHere(true)
        await settle(5)
        play.setHere(false)
        await wait { self.server.said == [false] && self.server.count(.leave) == 1 }
        XCTAssertFalse(play.session.isJoined)
    }

    func testJoinsOnceThereIsAConnection() async {
        server.failure = .offline
        let play = open()
        play.setHere(true)
        await wait { self.server.asked.count >= 2 }
        XCTAssertEqual(play.session.problem, GameFailure.offline.message)
        server.failure = nil
        await wait { play.session.isJoined }
        XCTAssertNil(play.session.problem)
        play.setHere(false)
    }

    func testJoinsOnceTheGameCanBeReadAgain() async {
        server.failure = .offline
        let play = open()
        play.setHere(true)
        await wait { self.server.asked.count >= 1 }
        play.changed(nil)
        await settle(80)
        server.failure = nil
        play.changed(server.game)
        await wait { play.session.isJoined }
        play.setHere(false)
    }

    func testAFullGameIsAskedOnlyOnce() async {
        server.failure = .refused(.full)
        let play = open()
        play.setHere(true)
        await wait { play.session.refusal != nil }
        XCTAssertEqual(play.session.refusal, GameFailure.refused(.full).message)
        server.draw("ben")
        await settle(100)
        XCTAssertEqual(server.asked, [.join])
        server.failure = .refused(.deleted)
        play.setHere(false)
        play.setHere(true)
        await wait { play.session.isDeleted }
    }

    func testAsksToGoOnOnlyWhenTheTimeIsUp() async {
        let play = open()
        play.setHere(true)
        await wait { play.session.isJoined }
        server.draw("ben", for: 200)
        XCTAssertEqual(play.session.secondsLeft, 1)
        await settle(80)
        XCTAssertEqual(server.count(.next), 0)
        // Nothing came of it, so again.
        await wait { self.server.count(.next) >= 2 }
        XCTAssertEqual(play.session.secondsLeft, 0)
        server.draw("ben", round: 2)
        XCTAssertEqual(play.session.secondsLeft, 40)
        let count = server.count(.next)
        await settle(150)
        XCTAssertEqual(server.count(.next), count)
        play.setHere(false)
    }

    func testStopsWhenTheGameEnds() async {
        server.draw("ben", for: 0)
        let play = open()
        play.setHere(true)
        await wait { self.server.count(.next) >= 1 }
        server.game.isFinished = true
        await settle(20)
        let count = server.asked.count
        await settle(150)
        XCTAssertEqual(server.asked.count, count)
        play.setHere(false)
        // The server has cleaned up already.
        XCTAssertEqual(server.said, [true])
    }

    func testTheDrawerGetsTheirWord() async {
        let play = open()
        play.setHere(true)
        await wait { play.session.isJoined }
        server.failure = .offline
        server.word = "cat"
        server.draw("ann")
        await wait { self.server.count(.join) >= 3 }
        XCTAssertNil(play.session.word)
        server.failure = nil
        await wait { play.session.word == .init(round: 1, text: "cat") }
        play.setHere(false)
    }

    // MARK: Drawing

    func testALineGoesOutInPartsThatMeet() async {
        let play = await openDrawing(.init(part: 30, retry: 40, nextDevice: 5))
        play.choose(.blue)
        play.penDown(x: 10, y: 10)
        play.penMove(x: 11, y: 11)
        XCTAssertEqual(play.pen?.points, [10, 10], "Too short to see")
        play.penMove(x: 20, y: 20)
        await wait { self.server.sent.count == 1 }
        play.penMove(x: 40, y: 20)
        play.penUp()
        XCTAssertEqual(server.sent, [
            StrokePart(round: 1, stroke: 0, part: 0, color: .blue, points: [10, 10, 20, 20]),
            StrokePart(round: 1, stroke: 0, part: 1, color: .blue, points: [20, 20, 40, 20]),
        ])
        XCTAssertNil(play.pen)
        // A dot.
        play.penDown(x: 5, y: 5)
        play.penUp()
        XCTAssertEqual(server.sent.last, StrokePart(round: 1, stroke: 1, part: 0, color: .blue, points: [5, 5]))
        XCTAssertEqual(play.session.canvas.parts, server.sent)
        await settle(80)
        XCTAssertEqual(server.sent.count, 3)
        play.setHere(false)
    }

    func testALongLineStaysWithinWhatTheRulesTake() async {
        let play = await openDrawing()
        play.penDown(x: 0, y: 0)
        for step in 1...250 { play.penMove(x: step * 4, y: step % 2 * 10) }
        play.penUp()
        XCTAssertGreaterThan(server.sent.count, 2)
        for part in server.sent {
            XCTAssertLessThanOrEqual(part.points.count, QuickDraw.maxPartNumbers)
        }
        for (first, second) in zip(server.sent, server.sent.dropFirst()) {
            XCTAssertEqual(Array(first.points.suffix(2)), Array(second.points.prefix(2)))
        }
        XCTAssertEqual(server.sent.last?.points.suffix(2), [1_000, 0])
        play.setHere(false)
    }

    func testUndoAndClear() async {
        server.stored = [StrokePart(round: 1, stroke: 4, part: 0, color: .red, points: [1, 1])]
        let play = await openDrawing()
        play.penDown(x: 10, y: 10)
        play.undo()
        XCTAssertEqual(server.erased, [], "Not under the finger")
        play.penUp()
        XCTAssertEqual(server.sent.map(\.id), ["1_5_0"], "After what was there")
        play.undo()
        XCTAssertEqual(server.erased, ["1_5_0"])
        play.penDown(x: 20, y: 20)
        play.penUp()
        XCTAssertEqual(server.sent.last?.id, "1_6_0", "A number is never used again")
        // A late echo doesn't bring anything back.
        server.strokeStreams.last?.yield(server.sent)
        await settle(20)
        XCTAssertEqual(play.session.canvas.parts.map(\.id), ["1_4_0", "1_6_0"])
        play.clear()
        XCTAssertEqual(server.erased, ["1_5_0", "1_4_0", "1_6_0"])
        XCTAssertEqual(play.session.canvas.parts, [])
        play.clear()
        play.undo()
        XCTAssertEqual(server.erased.count, 3)
        play.setHere(false)
    }

    func testErasesWithALineThatCanBeUndone() async {
        let play = await openDrawing()
        func dot(_ at: Int) {
            play.penDown(x: at, y: at)
            play.penUp()
        }
        play.choose(.red)
        dot(10)
        play.toggleEraser()
        XCTAssertTrue(play.session.isErasing)
        play.penDown(x: 10, y: 10)
        play.penMove(x: 30, y: 30)
        XCTAssertEqual(play.pen?.color, .eraser, "Seen at once by the one who draws too")
        play.penUp()
        XCTAssertEqual(server.sent.last, StrokePart(round: 1, stroke: 1, part: 0, color: .eraser, points: [10, 10, 30, 30]))
        play.undo()
        XCTAssertEqual(server.erased, ["1_1_0"])
        XCTAssertEqual(play.session.canvas.parts.map(\.color), [.red])
        XCTAssertTrue(play.session.isErasing)
        // Off again: the pen has the color it had.
        play.toggleEraser()
        dot(20)
        XCTAssertEqual(server.sent.last?.color, .red)
        // A color takes the pen, also the one it had.
        play.toggleEraser()
        play.choose(.red)
        XCTAssertFalse(play.session.isErasing)
        // An empty canvas has nothing to erase.
        play.toggleEraser()
        play.clear()
        XCTAssertFalse(play.session.isErasing)
        // Nor has a new round.
        play.toggleEraser()
        server.draw("ann", round: 2)
        XCTAssertFalse(play.session.isErasing)
        XCTAssertEqual(play.session.color, .red)
        play.setHere(false)
    }

    func testOnlyTheDrawerDrawsAndOnlyInTime() async {
        let play = await openDrawing()
        server.draw("ben")
        play.penDown(x: 1, y: 1)
        XCTAssertNil(play.pen)
        server.draw("ann", round: 2, for: 300)
        XCTAssertEqual(play.session.canvas.round, 2)
        play.penDown(x: 1, y: 1)
        XCTAssertNil(play.pen, "Nobody knows yet what was there")
        await wait { play.session.canvas.isLoaded }
        play.penDown(x: 1, y: 1)
        play.penMove(x: 50, y: 50)
        await wait { play.session.secondsLeft == 0 }
        XCTAssertNil(play.pen)
        XCTAssertEqual(server.sent.map(\.points), [[1, 1, 50, 50]], "The end of the line still counts")
        play.penDown(x: 1, y: 1)
        XCTAssertNil(play.pen)
        play.setHere(false)
    }

    func testEveryoneElseFollowsTheCanvas() async {
        server.draw("ben")
        let play = open()
        play.setHere(true)
        await wait { play.session.canvas.isLoaded }
        let part = StrokePart(round: 1, stroke: 0, part: 0, color: .green, points: [1, 1])
        server.strokeStreams.last?.yield([part])
        await wait { play.session.canvas.parts == [part] }
        server.guessStreams.last?.yield([WrongGuess(id: "g", uid: "cat", text: "dog")])
        await wait { play.session.guesses.count == 1 }
        // A listener that fails starts again.
        server.strokeStreams.last?.finish()
        await wait { self.server.strokeStreams.count == 2 }
        server.stored = []
        server.draw("cat", round: 2)
        XCTAssertEqual(play.session.canvas.parts, [])
        XCTAssertEqual(play.session.guesses, [])
        play.setHere(false)
    }

    // MARK: Guessing

    func testGuessing() async {
        server.draw("ben")
        let play = open()
        play.setHere(true)
        await wait { play.session.isJoined }
        play.type("  ")
        play.guess()
        XCTAssertEqual(server.asked, [.join])

        server.correct = false
        play.type(" sausage ")
        play.guess()
        XCTAssertEqual(play.session.typed, "")
        await wait { play.session.missed == "sausage" }
        XCTAssertEqual(server.asked.last, .guess(round: 1, text: "sausage"))
        XCTAssertEqual(play.session.misses, 1)
        play.type("c")
        XCTAssertNil(play.session.missed)

        server.failure = .offline
        play.type("cat")
        play.guess()
        await wait { play.session.problem != nil }
        XCTAssertEqual(play.session.typed, "cat")
        server.failure = nil
        server.correct = true
        play.guess()
        await wait { play.session.problem == nil }
        XCTAssertEqual(play.session.misses, 1)
        play.type(String(repeating: "a", count: 60))
        XCTAssertEqual(play.session.typed.count, QuickDraw.maxGuessLength)
        play.setHere(false)
    }

    func testSharesWhatIsTypedNowAndThen() async {
        server.draw("ben")
        let play = open(.init(draft: 100, retry: 40, nextDevice: 5))
        play.setHere(true)
        await wait { play.session.isJoined }
        for text in ["b", "be", "bea", "be"] { play.type(text) }
        XCTAssertEqual(server.drafts, ["b"], "The first at once, the others wait")
        await wait { self.server.drafts.count == 2 }
        XCTAssertEqual(server.drafts, ["b", "be"], "Only the latest")
        play.type("be ")
        await settle(150)
        XCTAssertEqual(server.drafts.count, 2)
        play.type("")
        XCTAssertEqual(server.drafts, ["b", "be", nil])
        await settle(150)

        // A sent guess stays until it was judged.
        server.drafts = []
        server.correct = false
        server.delay = 200
        play.type("boat")
        play.guess()
        await settle(120)
        XCTAssertEqual(server.drafts, ["boat"])
        await wait { self.server.drafts == ["boat", nil] }
        await settle(150)
        // Unless the next one is on its way by then.
        server.drafts = []
        play.type("ship")
        play.guess()
        play.type("s")
        await wait { play.session.misses == 2 }
        await settle(150)
        XCTAssertEqual(server.drafts, ["ship", "s"])

        // It goes with the round, and nothing is written between rounds.
        server.game.live?.phase = .reveal
        XCTAssertEqual(server.drafts, ["ship", "s", nil])
        play.type("late")
        server.draw("ben", round: 2)
        await settle(150)
        XCTAssertEqual(server.drafts.count, 3)
        play.type("x")
        play.setHere(false)
        XCTAssertEqual(server.drafts.suffix(2), ["x", nil])
        // What is still in the box shows again.
        play.setHere(true)
        await wait { play.session.isJoined }
        XCTAssertEqual(server.drafts.last, "x")
        play.setHere(false)
        XCTAssertTrue(server.draftStreams.isEmpty, "Only the drawer may look")
    }

    func testARightGuessStaysUntilTheRoundIsOver() async {
        server.draw("ben")
        server.correct = true
        let play = open(.init(draft: 10, retry: 40, nextDevice: 5))
        play.setHere(true)
        await wait { play.session.isJoined }
        play.type("cat")
        play.guess()
        await settle(80)
        XCTAssertEqual(server.drafts, ["cat"])
        server.game.live?.phase = .reveal
        XCTAssertEqual(server.drafts, ["cat", nil])
        play.setHere(false)
        XCTAssertEqual(server.drafts.count, 2)
    }

    func testTheDrawerSeesWhatTheOthersType() async {
        let play = await openDrawing()
        await wait { self.server.draftStreams.count == 1 }
        server.draftStreams.last?.yield([GuessDraft(uid: "ann", text: "me"), GuessDraft(uid: "ben", text: "bo")])
        await wait { play.session.drafts == [GuessDraft(uid: "ben", text: "bo")] }
        play.type("cat")
        XCTAssertEqual(server.drafts, [])
        server.game.live?.phase = .reveal
        XCTAssertEqual(play.session.drafts, [])
        server.draw("ann", round: 2)
        await wait { self.server.draftStreams.count == 2 }
        server.draw("ben", round: 3)
        await settle(80)
        XCTAssertEqual(server.draftStreams.count, 2)
        play.setHere(false)
    }

    func testTheDrawerCannotGuess() async {
        let play = await openDrawing()
        play.type("cat")
        play.guess()
        await settle(20)
        XCTAssertFalse(server.asked.contains { $0 != .join })
        play.setHere(false)
    }
}
