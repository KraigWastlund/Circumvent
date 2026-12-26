import FirebaseFunctions
import SwiftUI
import XCTest
@testable import Circumvent

final class ChatGameTests: XCTestCase {
    /// The examples the functions are tested against too.
    private static func contract() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func example(_ path: String...) throws -> [String: Any] {
        try path.reduce(try Self.contract()) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ json: [String: Any]) throws -> Value {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: json))
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat", "dan": " "]

    private func card(_ game: Any?, deleted: Bool = false) throws -> Message {
        var data = try example("card")
        data["createdAt"] = Date()
        data["game"] = game
        if deleted {
            data["deleted"] = true
            data["deletedAt"] = Date()
            data["deletedBy"] = "ann"
        }
        return try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
    }

    private func card() throws -> Message { try card(example("card", "game")) }

    // MARK: What the app sends

    private func encoded(_ value: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", kind: GameCard.triviaKind, level: .easy)),
            try example("startGame", "request") as NSDictionary
        )
        XCTAssertEqual(try TriviaLevel.allCases.map {
            try encoded(GameRepository.StartRequest(chatId: "chat1", kind: GameCard.triviaKind, level: $0))["level"] as? String
        }, ["easy", "medium", "hard", "mixed"])
        XCTAssertEqual(
            try encoded(GameRepository.GameRequest(chatId: "chat1", gameId: "game1")),
            try example("joinGame", "request") as NSDictionary
        )
        let submit = try example("submitGame", "request")
        let answers = try XCTUnwrap(submit["answers"] as? [Int])
        XCTAssertEqual(
            try encoded(GameRepository.SubmitRequest(chatId: "chat1", gameId: "game1", answers: answers)),
            submit as NSDictionary
        )
    }

    // MARK: What the server sends

    func testDecodesReplies() throws {
        XCTAssertEqual(try decode(GameRepository.StartReply.self, example("startGame", "reply")).gameId, "game1")

        guard case .questions(let questions) = try decode(GameEntry.self, example("joinGame", "replyBeforePlaying")) else {
            return XCTFail("Not questions")
        }
        XCTAssertEqual(questions.count, TriviaGame.questionCount)
        XCTAssertEqual(questions[2], TriviaQuestion(
            text: "Placeholder question 3", choices: ["Choice A", "Choice B", "Choice C", "Choice D"]
        ))

        guard case .result(let result) = try decode(GameEntry.self, example("joinGame", "replyAfterPlaying")) else {
            return XCTFail("Not a result")
        }
        XCTAssertEqual(result.score, 8)
        XCTAssertEqual(result.picks, [0, 1, 2, 3, 0, 1, 2, 3, 1, 2])
        XCTAssertEqual(result.questions.map(\.answer), [0, 1, 2, 3, 0, 1, 2, 3, 0, 1])
        XCTAssertEqual(result.scores, ["ann": 8, "ben": 6])
        XCTAssertTrue(result.finished)

        let sent = try decode(GameRepository.SubmitReply.self, example("submitGame", "reply")).result
        XCTAssertEqual(sent.scores, ["ann": 8])
        XCTAssertFalse(sent.finished)
    }

    func testDecodesDocuments() throws {
        XCTAssertEqual(
            TriviaGame(data: try example("openGame")), TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"])
        )
        XCTAssertEqual(
            TriviaGame(data: try example("finishedGame")),
            TriviaGame(isFinished: true, playerIds: ["ann", "ben"], playedIds: ["ann", "ben"])
        )
        XCTAssertEqual(TriviaResults(data: try example("newResults"))?.scores, [:])
        let results = try XCTUnwrap(TriviaResults(data: try example("results")))
        XCTAssertEqual(results.scores, ["ann": 8, "ben": 6])
        XCTAssertEqual(results.questions.count, TriviaGame.questionCount)

        for (field, value) in [("kind", "chess"), ("status", "paused"), ("playerIds", 3)] as [(String, Any)] {
            var bad = try example("openGame")
            bad[field] = value
            XCTAssertNil(TriviaGame(data: bad), field)
        }
        var bad = try example("results")
        bad["questions"] = [["text": "Placeholder question 1", "choices": ["Choice A"], "answer": 1] as [String: Any]]
        XCTAssertNil(TriviaResults(data: bad))
    }

    func testTriviaIsReadyWithEnoughQuestionsOfEveryDifficulty() {
        XCTAssertTrue(TriviaStatus(data: ["easy": 10, "medium": 10, "hard": 10]).isReady)
        XCTAssertTrue(TriviaStatus(data: ["easy": 60, "medium": 80, "hard": 60]).isReady)
        for difficulty in ["easy", "medium", "hard"] {
            for count in [9, 0, nil, "10"] as [Any?] {
                var data: [String: Any] = ["easy": 10, "medium": 10, "hard": 10]
                data[difficulty] = count
                XCTAssertFalse(TriviaStatus(data: data).isReady, difficulty)
            }
        }
        XCTAssertFalse(TriviaStatus(data: [:]).isReady)
    }

    // MARK: Refusals

    private func functionsError(_ code: FunctionsErrorCode, _ message: String, reason: String? = nil) -> NSError {
        var info: [String: Any] = [NSLocalizedDescriptionKey: message]
        if let reason { info[FunctionsErrorDetailsKey] = ["reason": reason] }
        return NSError(domain: FunctionsErrorDomain, code: code.rawValue, userInfo: info)
    }

    func testEveryRefusalIsKnownAndHasAMessage() throws {
        let contract = try Self.contract()
        var refusals = try XCTUnwrap(contract["refusals"] as? [String: String])
        let wordBomb = try XCTUnwrap(contract["wordBomb"] as? [String: Any])
        refusals.merge(try XCTUnwrap(wordBomb["refusals"] as? [String: String])) { first, _ in first }
        XCTAssertEqual(Set(refusals.keys), Set(GameFailure.Reason.allCases.map(\.rawValue)))
        for (code, sentence) in refusals {
            let failure = GameFailure(functionsError(.failedPrecondition, sentence, reason: code))
            XCTAssertEqual(failure, .refused(try XCTUnwrap(GameFailure.Reason(rawValue: code))))
            // This one says what to do on the screen it shows on.
            if code != "notJoined" { XCTAssertEqual(failure.message, sentence) }
        }
        let blocked = GameFailure.refused(.unavailable).message.lowercased()
        XCTAssertFalse(blocked.contains("block"))
    }

    func testOtherFailures() {
        // A code from a newer server.
        XCTAssertEqual(GameFailure(functionsError(.failedPrecondition, "Something new.", reason: "new")).message, "Something new.")
        let limit = "You've started a lot of games. Try again in an hour."
        XCTAssertEqual(GameFailure(functionsError(.resourceExhausted, limit)).message, limit)
        // Firebase's own answer when a function isn't there.
        XCTAssertEqual(GameFailure(functionsError(.notFound, "NOT FOUND")).message, "Games aren't ready yet.")
        XCTAssertEqual(GameFailure(functionsError(.unavailable, "")), .offline)
        XCTAssertEqual(GameFailure(functionsError(.deadlineExceeded, "")), .offline)
        XCTAssertEqual(GameFailure(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(GameFailure(functionsError(.unauthenticated, "")), .signedOut)
        XCTAssertEqual(GameFailure(functionsError(.permissionDenied, "")), .notAMember)
        XCTAssertEqual(GameFailure(functionsError(.internal, "INTERNAL")), .unknown)
        XCTAssertEqual(GameFailure(CocoaError(.coderInvalidValue)), .unknown)
        XCTAssertTrue(GameFailure.offline.message.contains("connection"))
    }

    // MARK: The card as a message

    func testCardIsReadFromTheMessage() throws {
        XCTAssertEqual(try card().game, .trivia(gameId: "game1", level: .easy))
        XCTAssertEqual(try card().gameId, "game1")
        for (level, title) in [
            "easy": "Easy Trivia", "medium": "Medium Trivia", "hard": "Hard Trivia", "mixed": "Mixed Trivia",
        ] {
            let message = try card(["id": "game1", "kind": "trivia", "level": level])
            XCTAssertEqual(message.liveGame?.mode.title, title)
            XCTAssertEqual(MessageHelpers.previewText(for: message), "Trivia")
        }
        XCTAssertNil(try card(nil).game)
        XCTAssertNotNil(MessageHelpers.copyableText(for: try card(nil)))
    }

    func testBrokenOrUnknownGameShowsItsTextButCantBeCopiedOrEdited() throws {
        let bad: [Any] = [
            "game1", ["kind": "trivia", "level": "easy"], ["id": "a/b", "kind": "trivia", "level": "easy"],
            ["id": "game1", "kind": "chess", "level": "easy"],
            ["id": "game1", "kind": "trivia"], ["id": "game1", "kind": "trivia", "level": "expert"],
        ]
        for value in bad {
            let message = try card(value)
            XCTAssertNil(message.gameId, "\(value)")
            XCTAssertEqual(MessageHelpers.previewText(for: message), "Ann started Trivia. Update Yak Yak to play.")
            XCTAssertNil(MessageHelpers.copyableText(for: message))
            XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        }
    }

    func testWhatCanBeDoneWithACard() throws {
        let message = try card()
        XCTAssertNil(MessageHelpers.copyableText(for: message))
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canReact(to: message))
        XCTAssertTrue(MessageReply.canReply(to: message))
        XCTAssertTrue(MessagePins.canPin(message))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
        XCTAssertFalse(MessageDeletion.canDelete(message, currentUid: "ben"))

        let quote = MessageReply.quote(of: message, senderName: "Ann", senderColorHex: nil)
        XCTAssertEqual(quote.text, "Trivia")
        XCTAssertEqual(quote.symbol, GameMode.trivia(.easy).symbol)
    }

    func testDeletedCardHasNoGame() throws {
        XCTAssertTrue(MessageDeletion.clearedFields.contains("game"))
        // App versions from before games leave the field.
        let message = try card(example("card", "game"), deleted: true)
        XCTAssertTrue(message.isDeleted)
        XCTAssertNil(message.gameId)
        XCTAssertEqual(MessageHelpers.previewText(for: message), MessageHelpers.previewText(for: try card(nil, deleted: true)))
    }

    // MARK: What the card says

    private func state(
        _ game: TriviaGame?, scores: [String: Int]? = nil, unavailable: Bool = false, uid: String = "ann"
    ) -> GameCardState {
        let results = scores.map { GameResults.trivia(TriviaResults(questions: [], scores: $0)) }
        return GameCardState(
            FollowedGame(game: game, results: results, isUnavailable: unavailable), uid: uid, name: { self.names[$0] }
        )
    }

    func testOpenCard() {
        XCTAssertEqual(state(TriviaGame()), GameCardState(status: "Nobody has played yet", action: "Play"))
        XCTAssertEqual(
            state(TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ben"])),
            GameCardState(status: "1 person has played", action: "Play")
        )
        XCTAssertEqual(
            state(TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ben", "ann"])),
            GameCardState(status: "2 people have played. Waiting for the others.", action: "See Results")
        )
        let full = TriviaGame(playerIds: (1...16).map { "p\($0)" }, playedIds: ["p1"])
        XCTAssertEqual(state(TriviaGame(playerIds: Array(full.playerIds.dropLast()))).action, "Play")
        XCTAssertEqual(state(full), GameCardState(status: "1 person has played. This game is full."))
        XCTAssertEqual(state(full, uid: "p2").action, "Play")
        XCTAssertEqual(state(full, uid: "p1").action, "See Results")
    }

    func testFinishedCard() {
        let game = TriviaGame(isFinished: true, playerIds: ["ben", "ann", "cat"], playedIds: ["ben", "ann", "cat"])
        let won = state(game, scores: ["ben": 5, "ann": 8, "cat": 5], uid: "zoe")
        XCTAssertEqual(won.status, "Ann won Trivia with 8 out of 10")
        XCTAssertEqual(won.scores.map(\.name), ["Ann", "Ben", "Cat"])
        XCTAssertEqual(won.scores.map(\.score), [8, 5, 5])
        XCTAssertEqual(won.scores.map(\.isWinner), [true, false, false])
        XCTAssertEqual(won.action, "See Results")

        XCTAssertEqual(state(game, scores: ["ben": 8, "ann": 8, "cat": 5]).status, "Ben and Ann tied at Trivia with 8 out of 10")
        XCTAssertEqual(state(game, scores: ["ben": 8, "ann": 8, "cat": 8]).status, "Ben, Ann and Cat tied at Trivia with 8 out of 10")
        // Until the scores arrive.
        XCTAssertEqual(state(game).status, "This game has ended")
        XCTAssertEqual(
            state(TriviaGame(isFinished: true, playerIds: ["ann"]), scores: [:]),
            GameCardState(status: "Nobody played this game", action: "See Results")
        )
        for unknown in ["dan", "zoe"] {
            let game = TriviaGame(isFinished: true, playerIds: [unknown], playedIds: [unknown])
            XCTAssertEqual(state(game, scores: [unknown: 3]).status, "Someone won Trivia with 3 out of 10")
        }
    }

    func testCardWithoutAGame() {
        XCTAssertEqual(state(nil), GameCardState(status: "Loading…"))
        XCTAssertEqual(state(nil, unavailable: true), GameCardState(status: "This game can't be opened right now"))
    }

    /// The same scores as in `firebase/functions/test/games.test.ts`.
    func testWinnersMatchTheServer() {
        let scores = ["ann": 7, "ben": 9, "cat": 9, "dan": 0]
        XCTAssertEqual(TriviaGame.winners(playedIds: ["cat", "ann", "ben", "dan"], scores: scores), ["cat", "ben"])
        XCTAssertEqual(TriviaGame.winners(playedIds: ["ann"], scores: scores), ["ann"])
        XCTAssertEqual(TriviaGame.winners(playedIds: ["dan"], scores: scores), ["dan"])
        XCTAssertEqual(TriviaGame.winners(playedIds: [], scores: [:]), [])
    }

    // MARK: Following

    /// Counts the listeners that are open, and lets a test send values.
    private final class Source {
        var games: [String: (TriviaGame?) -> Void] = [:]
        var results: [String: (GameResults?) -> Void] = [:]
        var started: [String] = []
        var people: Set<String> = []

        var feed: GameFeed {
            GameFeed(
                uid: "ann",
                listenToGame: { id, onChange in
                    self.started.append(id)
                    self.games[id] = onChange
                    return { self.games[id] = nil }
                },
                listenToResults: { id, onChange in
                    self.started.append("\(id) results")
                    self.results[id] = onChange
                    return { self.results[id] = nil }
                },
                onPeople: { self.people.formUnion($0) }
            )
        }
    }

    func testFollowsACardWhileItIsOnScreenOrOpen() {
        let source = Source()
        let follower = GameFollower()
        follower.cardAppeared("g", feed: source.feed)
        follower.cardAppeared("g", feed: source.feed)
        XCTAssertEqual(source.started, ["g"])
        source.games["g"]?(TriviaGame(playerIds: ["ben"]))
        XCTAssertEqual(source.people, ["ben"])

        follower.setOpen("g", feed: source.feed)
        follower.cardDisappeared("g")
        XCTAssertNotNil(source.games["g"], "Its screen is still open")
        XCTAssertEqual(source.started, ["g"])
        follower.setOpen(nil, feed: source.feed)
        XCTAssertNil(source.games["g"])
        XCTAssertEqual(follower.games["g"]?.game?.playerIds, ["ben"], "Still there to show when it comes back")

        follower.cardAppeared("g", feed: source.feed)
        follower.setOpen("g", feed: source.feed)
        follower.setOpen(nil, feed: source.feed)
        XCTAssertNotNil(source.games["g"], "Its card is still on screen")
    }

    func testReadsResultsOnlyOnceAllowed() {
        let source = Source()
        let follower = GameFollower()
        for id in ["played", "finished"] { follower.cardAppeared(id, feed: source.feed) }
        for id in ["played", "finished"] { source.games[id]?(TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ben"])) }
        XCTAssertTrue(source.results.isEmpty)

        source.games["played"]?(TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ben", "ann"]))
        source.games["finished"]?(TriviaGame(isFinished: true, playerIds: ["ann", "ben"], playedIds: ["ben"]))
        XCTAssertEqual(Set(source.results.keys), ["played", "finished"])
        source.results["played"]?(.trivia(TriviaResults(questions: [], scores: ["ben": 3])))
        XCTAssertEqual(follower.games["played"]?.results?.trivia?.scores, ["ben": 3])

        follower.cardDisappeared("played")
        XCTAssertNil(source.results["played"])
    }

    func testARefusedGameIsTriedAgainNextTime() {
        let source = Source()
        let follower = GameFollower()
        follower.cardAppeared("g", feed: source.feed)
        source.games["g"]?(nil)
        XCTAssertEqual(follower.games["g"]?.isUnavailable, true)
        XCTAssertNil(source.games["g"])
        follower.setOpen("g", feed: source.feed)
        XCTAssertEqual(source.started, ["g", "g"])
        source.games["g"]?(TriviaGame())
        XCTAssertEqual(follower.games["g"], FollowedGame(game: TriviaGame()))
    }

    @MainActor
    func testRefusedResultsDontLoadForever() {
        let source = Source()
        let follower = GameFollower()
        let finished = TriviaGame(isFinished: true, playerIds: ["ben"], playedIds: ["ben"])
        follower.cardAppeared("g", feed: source.feed)
        source.games["g"]?(finished)
        let play = open(FakeGameServer())
        XCTAssertEqual(content(play, follower.games["g"]), .loading)
        source.results["g"]?(nil)
        XCTAssertNil(source.results["g"])
        XCTAssertEqual(content(play, follower.games["g"]), .message("The results can't be opened right now."))

        follower.cardDisappeared("g")
        follower.cardAppeared("g", feed: source.feed)
        source.games["g"]?(finished)
        source.results["g"]?(.trivia(TriviaResults(questions: FakeGameServer.answered, scores: ["ben": 4])))
        guard case .results = content(play, follower.games["g"]) else { return XCTFail("Not results") }
    }

    func testStopsWhenTheThreadGoesAway() {
        let source = Source()
        var follower: GameFollower? = GameFollower()
        follower?.cardAppeared("g", feed: source.feed)
        source.games["g"]?(TriviaGame(isFinished: true))
        XCTAssertEqual(source.results.count, 1)
        follower = nil
        XCTAssertTrue(source.games.isEmpty)
        XCTAssertTrue(source.results.isEmpty)
    }

    // MARK: Playing

    @MainActor
    private func open(_ server: FakeGameServer) -> GamePlay {
        GamePlay(chatId: "chat1", gameId: "game1", server: server)
    }

    @MainActor
    private func content(_ play: GamePlay, _ followed: FollowedGame? = FollowedGame(game: TriviaGame())) -> GameScreenContent {
        GameScreenContent(session: play.session, followed: followed, uid: "ann", name: { self.names[$0] })
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    @MainActor
    private func answerAll(_ play: GamePlay, _ picks: [Int]) {
        for pick in picks {
            play.choose(pick)
            play.next()
        }
    }

    private static let picks = [0, 1, 2, 3, 0, 1, 2, 3, 1, 2]

    @MainActor
    func testOnlyPlayTakesAPlace() async {
        let server = FakeGameServer()
        let play = open(server)
        play.followCard { _ in {} }
        XCTAssertEqual(content(play), .ready(.init(played: "Nobody has played yet", canPlay: true)))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(server.joins, 0)

        play.play()
        play.play()
        await waitUntil { play.session.phase == .answering }
        XCTAssertEqual(server.joins, 1)

        let full = FollowedGame(game: TriviaGame(playerIds: (1...16).map { "p\($0)" }))
        XCTAssertEqual(content(open(server), full), .ready(.init(played: "Nobody has played yet", canPlay: false)))
        XCTAssertEqual(content(open(server), nil), .loading)
        XCTAssertEqual(content(open(server), FollowedGame(isUnavailable: true)), .message("This game can't be opened right now."))
    }

    @MainActor
    func testAnswersEveryQuestionInOrder() async {
        let server = FakeGameServer()
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .answering }
        XCTAssertFalse(play.session.blocksSwipe)

        for (index, pick) in Self.picks.enumerated() {
            guard case .question(let question) = content(play) else { return XCTFail("Question \(index + 1)") }
            XCTAssertEqual(question.number, index + 1)
            XCTAssertEqual(question.total, 10)
            XCTAssertNil(question.choice)
            play.next()
            XCTAssertEqual(content(play), .question(question), "Next needs a choice")
            play.choose(3 - pick)
            play.choose(pick)
            XCTAssertTrue(play.session.hasUnsentAnswers)
            play.next()
        }
        await waitUntil { play.session.phase == .results }
        XCTAssertEqual(server.submitted, [Self.picks])
        XCTAssertFalse(play.session.blocksSwipe)

        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertEqual(results.own, "You got 8 out of 10")
        XCTAssertNil(results.notice)
        XCTAssertEqual(results.scores.map(\.id), ["ann"])
        XCTAssertFalse(results.scores[0].isWinner, "Others can still play")
        XCTAssertEqual(results.questions.map(\.isRight), Array(repeating: true, count: 8) + [false, false])
        XCTAssertEqual(results.questions[8].ownChoice, "Choice B")
        XCTAssertEqual(results.questions[8].rightChoice, "Choice A")
        XCTAssertNil(results.questions[0].ownChoice)
    }

    @MainActor
    func testFailedSendKeepsTheAnswers() async {
        let server = FakeGameServer()
        server.submitFailures = [.offline]
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .answering }
        answerAll(play, Self.picks)
        XCTAssertEqual(content(play), .sending)
        await waitUntil { play.session.errorText != nil }
        XCTAssertEqual(content(play), .sendFailed(GameFailure.offline.message))
        XCTAssertTrue(play.session.hasUnsentAnswers)

        play.retrySending()
        XCTAssertEqual(content(play), .sending)
        play.retrySending()
        await waitUntil { play.session.phase == .results }
        XCTAssertEqual(server.submitted, [Self.picks, Self.picks])

        // Closing the screen drops everything.
        let again = open(server)
        again.play()
        await waitUntil { again.session.phase == .answering }
        XCTAssertEqual(again.session.picks, [])
    }

    @MainActor
    func testEndedWhileAnswering() async {
        let server = FakeGameServer()
        server.submitFailures = [.refused(.ended)]
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .answering }
        answerAll(play, Self.picks)
        await waitUntil { play.session.phase == .results }
        XCTAssertEqual(content(play), .loading, "Until the results can be read")

        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben"]),
            results: .trivia(TriviaResults(questions: FakeGameServer.answered, scores: ["ben": 4]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "This game has ended, so your answers weren't counted.")
        XCTAssertNil(results.own)
        XCTAssertEqual(results.status, "Ben won Trivia with 4 out of 10")
        XCTAssertEqual(results.questions.map(\.isRight), Array(repeating: nil, count: 10))
    }

    @MainActor
    func testEndedWhenPlayIsTapped() async {
        let server = FakeGameServer()
        server.joinFailures = [.refused(.ended)]
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .results }
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben"], playedIds: ["ben"]),
            results: .trivia(TriviaResults(questions: FakeGameServer.answered, scores: ["ben": 4]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, GameFailure.refused(.ended).message)
        XCTAssertEqual(results.status, "Ben won Trivia with 4 out of 10")
    }

    @MainActor
    func testRefusedPlayStaysOnTheFirstScreen() async {
        let server = FakeGameServer()
        server.joinFailures = [.refused(.full)]
        let play = open(server)
        play.play()
        await waitUntil { play.session.errorText != nil }
        XCTAssertEqual(content(play), .ready(.init(
            played: "Nobody has played yet", canPlay: true, errorText: "This game is full."
        )))
    }

    @MainActor
    func testReopenedGameShowsOwnPicks() async {
        let server = FakeGameServer()
        server.entry = .result(FakeGameServer.result)
        let play = open(server)
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ann", "ben"], playedIds: ["ann", "ben"]),
            results: .trivia(TriviaResults(questions: FakeGameServer.answered, scores: ["ann": 8, "ben": 9]))
        )
        guard case .results(let before) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertNil(before.own)
        play.loadOwnResult()
        play.loadOwnResult()
        await waitUntil { play.session.own != nil }
        XCTAssertEqual(server.joins, 1)
        guard case .results(let after) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(after.own, "You got 8 out of 10")
        // The newest scores, not those from the reply.
        XCTAssertEqual(after.status, "Ben won Trivia with 9 out of 10")
    }

    @MainActor
    func testOnlyATombstoneIsADeletedGame() async throws {
        let play = open(FakeGameServer())
        var send: ((Message?) -> Void)?
        play.followCard { onChange in
            send = onChange
            return { send = nil }
        }
        // Normal just after a game was started.
        send?(nil)
        send?(try card())
        XCTAssertFalse(play.session.isDeleted)
        send?(try card(nil, deleted: true))
        XCTAssertEqual(content(play), .message("This game was deleted."))
        play.stopFollowingCard()
        XCTAssertNil(send)
    }

    @MainActor
    func testDeletionReplacesEveryStep() async throws {
        let tombstone = try card(nil, deleted: true)
        for step in ["question", "sending", "results"] {
            let play = open(FakeGameServer())
            var send: ((Message?) -> Void)?
            play.followCard { onChange in
                send = onChange
                return {}
            }
            play.play()
            await waitUntil { play.session.phase == .answering }
            if step != "question" { answerAll(play, Self.picks) }
            if step == "results" { await waitUntil { play.session.phase == .results } }
            send?(tombstone)
            XCTAssertEqual(content(play), .message("This game was deleted."), step)
        }
        let server = FakeGameServer()
        server.joinFailures = [.refused(.deleted)]
        let play = open(server)
        play.play()
        await waitUntil { play.session.isDeleted }
    }

    // MARK: On screen

    @Observable
    final class Host {
        var isOpen = false
    }

    private struct Screen: View {
        @Bindable var host: Host
        let play: GamePlay
        let listen: (@escaping (Message?) -> Void) -> () -> Void

        var body: some View {
            Color.clear.sheet(isPresented: $host.isOpen) {
                GameSheet(
                    play: play, level: .easy, followed: FollowedGame(game: TriviaGame()), uid: "ann",
                    name: { _ in nil }, listenToCard: listen
                )
            }
        }
    }

    /// The person is told, and the screen stays until they have read it.
    @MainActor
    func testDeletedGameSaysSo() async throws {
        let host = Host()
        let play = open(FakeGameServer())
        var send: ((Message?) -> Void)?
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let root = UIHostingController(rootView: Screen(host: host, play: play) { onChange in
            send = onChange
            return { send = nil }
        })
        window.rootViewController = root
        window.makeKeyAndVisible()
        host.isOpen = true
        await waitUntil { send != nil && root.presentedViewController != nil }
        play.play()
        await waitUntil { play.session.phase == .answering }

        send?(try card(nil, deleted: true))
        await waitUntil { root.presentedViewController?.presentedViewController is UIAlertController }
        let alert = try XCTUnwrap(root.presentedViewController?.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, "This game was deleted")
        XCTAssertEqual(alert.actions.map(\.title), ["OK"])
        XCTAssertTrue(host.isOpen)

        host.isOpen = false
        await waitUntil { send == nil }
    }

    private func menu(formatting: Bool = false, starting: Bool = false, trivia: Bool = true) -> AttachmentMenu {
        AttachmentMenu(
            hasFormatting: formatting, isStartingGame: starting, isTriviaReady: trivia, isFormatLocked: false,
            onLibrary: {}, onCamera: {}, onGif: {}, onPoll: {}, onGame: { _ in }, onLists: {}, onFormat: {}
        )
    }

    /// Opens the menu and passes it to `read`.
    @MainActor
    private func open(_ menu: AttachmentMenu, read: (UIMenu) throws -> Void) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: menu)
        window.makeKeyAndVisible()

        func button(in view: UIView) -> UIButton? {
            (view as? UIButton) ?? view.subviews.lazy.compactMap(button).first
        }
        await waitUntil { button(in: window)?.menu != nil }
        // SwiftUI fills the menu when it opens.
        let plus = try XCTUnwrap(button(in: window))
        guard #available(iOS 17.4, *) else { throw XCTSkip("Needs iOS 17.4 to open a menu") }
        plus.performPrimaryAction()
        await waitUntil { plus.menu?.children.contains { $0.title == "Lists" } == true }
        try read(try XCTUnwrap(plus.menu))
    }

    @MainActor
    func testMenuOffersTriviaAtEveryLevel() async throws {
        try await open(menu()) { menu in
            let game = try XCTUnwrap(menu.children.first { $0.title == "Games" } as? UIMenu)
            let daily = try XCTUnwrap(game.children.last as? UIMenu)
            XCTAssertEqual(daily.children.map(\.title), ["Trivia", "Daily Word", "Gem Blitz", "Word Rush", "Four of a Kind", "2048 Sprint", "Mini Sudoku"])
            let trivia = try XCTUnwrap(daily.children.first as? UIMenu)
            XCTAssertEqual(trivia.children.map(\.title), ["Easy", "Medium", "Hard", "Mixed"])
        }
    }

    @MainActor
    func testMenuLeavesOutTriviaWithoutQuestions() async throws {
        try await open(menu(trivia: false)) { menu in
            let game = try XCTUnwrap(menu.children.first { $0.title == "Games" } as? UIMenu)
            let daily = try XCTUnwrap(game.children.last as? UIMenu)
            XCTAssertEqual(daily.children.map(\.title), ["Daily Word", "Gem Blitz", "Word Rush", "Four of a Kind", "2048 Sprint", "Mini Sudoku"])
        }
    }

    @MainActor
    func testMenuHasLiveGamesInTheirOwnSection() async throws {
        try await open(menu()) { menu in
            let game = try XCTUnwrap(menu.children.first { $0.title == "Games" } as? UIMenu)
            XCTAssertEqual(game.children.map(\.title), ["Live", "Daily"])
            let live = try XCTUnwrap(game.children.first as? UIMenu)
            // Shows its games under a heading, not behind a row.
            XCTAssertTrue(live.options.contains(.displayInline))
            XCTAssertEqual(live.children.map(\.title), ["Word Fuse", "Doodle Guess"])
        }
    }

    func testEveryGameIsInOneCategory() {
        let games = GameCategory.allCases.flatMap { $0.games(isTriviaReady: true) }
        XCTAssertEqual(games.count, GameMode.menu.count)
        XCTAssertEqual(Set(games), Set(GameMode.menu))
        XCTAssertEqual(GameCategory.live.games(isTriviaReady: false), [.wordBomb, .quickDraw])
    }

    func testMenuRedrawsOnlyForWhatItShows() {
        XCTAssertEqual(menu(), menu())
        XCTAssertNotEqual(menu(), menu(starting: true))
        XCTAssertNotEqual(menu(), menu(formatting: true))
        XCTAssertNotEqual(menu(), menu(trivia: false))
    }
}

/// Answers like the server, with placeholder questions.
final class FakeGameServer: GamePlaying, @unchecked Sendable {
    static let choices = ["Choice A", "Choice B", "Choice C", "Choice D"]
    static let answered = (0..<10).map {
        AnsweredTriviaQuestion(text: "Placeholder question \($0 + 1)", choices: choices, answer: $0 % 4)
    }
    static let result = TriviaResult(
        score: 8, picks: [0, 1, 2, 3, 0, 1, 2, 3, 1, 2], questions: answered, scores: ["ann": 8], finished: false
    )

    var entry = GameEntry.questions(answered.map { TriviaQuestion(text: $0.text, choices: $0.choices) })
    var joinFailures: [GameFailure] = []
    var submitFailures: [GameFailure] = []
    private(set) var joins = 0
    private(set) var submitted: [[Int]] = []

    @MainActor
    func join(chatId: String, gameId: String) async throws -> GameEntry {
        joins += 1
        if !joinFailures.isEmpty { throw joinFailures.removeFirst() }
        return entry
    }

    @MainActor
    func submit(chatId: String, gameId: String, answers: [Int]) async throws -> TriviaResult {
        submitted.append(answers)
        if !submitFailures.isEmpty { throw submitFailures.removeFirst() }
        return Self.result
    }
}
