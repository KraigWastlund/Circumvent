import XCTest
@testable import Circumvent

final class WordBombTests: XCTestCase {
    private struct NotShown: Error {}

    /// The examples the functions are tested against too.
    private static func contract() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(all["wordBomb"] as? [String: Any])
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

    private func bomb(_ key: String) throws -> BombState {
        var game = try example("newGame")
        game["bomb"] = try example(key)
        return try XCTUnwrap(TriviaGame(data: game)?.bomb)
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .wordBomb)),
            try example("startGame", "request") as NSDictionary
        )
        let actions: [(String, BombAction)] = [
            ("join", .join), ("leave", .leave), ("start", .start),
            ("word", .word(turn: 1, word: "station")), ("boom", .boom(turn: 1)),
        ]
        for (name, action) in actions {
            XCTAssertEqual(
                try encoded(GameRepository.BombRequest(chatId: "chat1", gameId: "game1", action: action)),
                try example("playWordBomb", name) as NSDictionary
            )
        }
    }

    func testDecodesReplies() throws {
        let started = try decoded(GameRepository.StartReply.self, example("startGame", "replyWhenStarted"))
        XCTAssertEqual(started.today, .started)
        XCTAssertEqual(
            try decoded(BombReply.self, example("playWordBomb", "reply")), BombReply(now: 1_767_268_800_000)
        )
        XCTAssertEqual(
            try decoded(BombReply.self, example("playWordBomb", "replyWithProblem")),
            BombReply(now: 1_767_268_800_000, problem: .notAWord)
        )
        XCTAssertEqual(try decoded(BombReply.self, ["now": 1, "problem": "somethingNew"]).problem, .notAWord)
        XCTAssertEqual(try Self.contract()["problems"] as? [String], BombProblem.allCases.map(\.rawValue))
        XCTAssertEqual(
            try example("refusals")["needsPlayers"] as? String, GameFailure.refused(.needsPlayers).message
        )
    }

    func testDecodesTheGame() throws {
        XCTAssertEqual(TriviaGame(data: try example("newGame")), TriviaGame(bomb: BombState()))
        var broken = try example("newGame")
        broken["bomb"] = nil
        XCTAssertNil(TriviaGame(data: broken))
        // It has no results, so nothing listens for them.
        let finished = FollowedGame(game: TriviaGame(isFinished: true, playedIds: ["ann"], bomb: BombState()))
        XCTAssertFalse(finished.canReadResults("ann"))

        let lobby = try bomb("inTheLobby")
        XCTAssertEqual(lobby, BombState(circle: ["ann", "ben"], host: "ann"))

        let word = try bomb("afterAWord")
        XCTAssertNil(word.host)
        XCTAssertEqual(
            word.current, BombTurn(uid: "ben", combo: "er", startsAt: 1_767_268_805_300, endsAt: 1_767_268_819_900)
        )
        XCTAssertEqual(word.last, .found(uid: "ann", word: "station"))
        XCTAssertEqual(try bomb("afterABoom").last, .boom(uid: "ben", combo: "er"))
        let over = try bomb("afterTheRound")
        XCTAssertNil(over.current)
        XCTAssertEqual(over.winner, "ann")
        XCTAssertEqual(over.wins, ["ann": 1])
        XCTAssertEqual(over.circle, ["ann", "cat"])
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .wordBomb(gameId: "game1"))
        XCTAssertEqual(message.gameId, "game1")
        XCTAssertEqual(MessageHelpers.previewText(for: message), try Self.contract()["chatPreview"] as? String)
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
        XCTAssertTrue(GameMode.wordBomb.coversScreen)
    }

    func testTheFastestReplyTellsTheTime() {
        var device = 1_000
        var clock = ServerClock(clock: { device }, guess: 50_000)
        XCTAssertEqual(clock.now, 50_000)
        device += 2_000
        clock.learn(90_000, askedAt: 1_000)
        XCTAssertEqual(clock.now, 91_000)
        device += 100
        clock.learn(90_500, askedAt: 3_000)
        XCTAssertEqual(clock.now, 90_550)
        // Slower than the last one.
        device += 5_000
        clock.learn(0, askedAt: 3_100)
        XCTAssertEqual(clock.now, 95_550)
    }

    // MARK: What it says

    private let round = BombState(
        round: 2, circle: ["ann", "ben", "cat"], players: ["ann", "ben"], lives: ["ann": 3, "ben": 1], turn: 5,
        current: BombTurn(uid: "ben", combo: "er", startsAt: 0, endsAt: 10_000),
        last: .found(uid: "ann", word: "station"), wins: ["ann": 1]
    )

    private func followed(_ bomb: BombState, isFinished: Bool = false) -> FollowedGame {
        FollowedGame(game: TriviaGame(
            isFinished: isFinished, playerIds: ["ann", "ben", "cat"], playedIds: ["ann", "ben"], bomb: bomb
        ))
    }

    private func content(
        _ bomb: BombState, uid: String = "ann", session: WordBombSession = WordBombSession(), isFinished: Bool = false
    ) -> WordBombContent {
        WordBombContent(session: session, followed: followed(bomb, isFinished: isFinished), uid: uid) { names[$0] }
    }

    private func shownRound(_ bomb: BombState, uid: String = "ann") throws -> WordBombContent.Round {
        guard case .round(let round) = content(bomb, uid: uid) else { throw NotShown() }
        return round
    }

    private func waiting(_ bomb: BombState, uid: String = "ann") throws -> WordBombContent.Waiting {
        guard case .waiting(let waiting) = content(bomb, uid: uid) else { throw NotShown() }
        return waiting
    }

    private func card(_ bomb: BombState, uid: String = "ann", isFinished: Bool = false) -> GameCardState {
        GameCardState(followed(bomb, isFinished: isFinished), mode: .wordBomb, uid: uid) { names[$0] }
    }

    func testEveryoneSeesTheRoundTheirWay() throws {
        let ann = try shownRound(round)
        XCTAssertEqual(ann.role, .playing)
        XCTAssertEqual(ann.headline, "Ben has the bomb")
        XCTAssertEqual(ann.event, "You: STATION")
        XCTAssertNil(ann.hint)
        XCTAssertEqual(ann.players.map(\.spoken), ["You, 3 lives left", "Ben, 1 life left, has the bomb"])
        let ben = try shownRound(round, uid: "ben")
        XCTAssertEqual(ben.role, .hasBomb)
        XCTAssertEqual(ben.headline, "Your turn!")
        XCTAssertEqual(ben.event, "Ann: STATION")
        let cat = try shownRound(round, uid: "cat")
        XCTAssertEqual(cat.role, .watching)
        XCTAssertEqual(cat.hint, "You're watching. You're in when the next round starts.")
    }

    func testABangSaysWhoItHit() throws {
        var hit = round
        hit.last = .boom(uid: "ben", combo: "tr")
        XCTAssertEqual(try shownRound(hit).event, "Boom! Ben lost a life")
        hit.lives["ben"] = 0
        hit.current?.uid = "ann"
        XCTAssertEqual(try shownRound(hit).event, "Boom! Ben is out")
        let ben = try shownRound(hit, uid: "ben")
        XCTAssertEqual(ben.event, "Boom! You're out")
        XCTAssertEqual(ben.hint, "You're out. You're back in when the next round starts.")
        XCTAssertTrue(ben.moment.isBoom)
    }

    func testBetweenRounds() throws {
        let first = try waiting(BombState(circle: ["ann"]))
        XCTAssertNil(first.headline)
        // Nobody's app has the button for the host.
        XCTAssertEqual(first.action, "Start Round 1")
        XCTAssertFalse(first.canStart)
        XCTAssertTrue(first.isFirst)
        XCTAssertEqual(first.hint, "Waiting for someone else to open the game…")
        var over = round
        over.current = nil
        over.winner = "ann"
        let next = try waiting(over)
        XCTAssertEqual(next.headline, "You won round 2!")
        XCTAssertEqual(next.action, "Start Round 3")
        XCTAssertTrue(next.canStart)
        XCTAssertNil(next.hint)
        XCTAssertEqual(next.scores.map(\.name), ["Ann", "Ben"])
        XCTAssertEqual(next.scores.map(\.text), ["1", "0"])
        XCTAssertFalse(try waiting(over, uid: "eve").canStart)
    }

    func testTheHostStartsTheFirstRound() throws {
        let host = try waiting(BombState(circle: ["ann", "ben"], host: "ann"))
        XCTAssertEqual(host.action, "Play")
        XCTAssertTrue(host.canStart)
        XCTAssertEqual(host.hint, "Tap Play when everyone is here.")
        XCTAssertEqual(host.players.map(\.name), ["You", "Ben"])
        let other = try waiting(BombState(circle: ["ann", "ben"], host: "ann"), uid: "ben")
        XCTAssertNil(other.action)
        XCTAssertFalse(other.canStart)
        XCTAssertEqual(other.hint, "Waiting for Ann to start…")
        let alone = try waiting(BombState(circle: ["ann"], host: "ann"))
        XCTAssertEqual(alone.action, "Play")
        XCTAssertFalse(alone.canStart)
        XCTAssertEqual(alone.hint, "Waiting for someone else to open the game…")
    }

    func testTheEnd() {
        var over = round
        over.current = nil
        guard case .ended(let status, let scores) = content(over, isFinished: true) else { return XCTFail("Not over") }
        XCTAssertEqual(status, "Ann won Word Fuse with 1 round")
        XCTAssertEqual(scores.map(\.isWinner), [true, false])
        over.wins = ["ann": 2, "ben": 2]
        XCTAssertEqual(card(over, isFinished: true).status, "Ann and Ben tied at Word Fuse with 2 rounds")
        over.wins = [:]
        XCTAssertEqual(card(over, isFinished: true).status, "Nobody won a round")
        XCTAssertEqual(
            content(round, session: WordBombSession(isDeleted: true)), .message(GameFailure.refused(.deleted).message)
        )
    }

    func testTheCardIsLive() {
        XCTAssertEqual(card(round), GameCardState(status: "Round 2: Ben has the bomb with ER", action: "Join"))
        XCTAssertEqual(card(round, uid: "cat").action, "Watch")
        XCTAssertEqual(card(round, uid: "ben").status, "Round 2: You have the bomb with ER")
        XCTAssertEqual(card(BombState()), GameCardState(status: "Nobody is waiting to play yet", action: "Join"))
        XCTAssertEqual(card(BombState(circle: ["ann"])).status, "1 person is ready to play")
        var over = round
        over.current = nil
        over.winner = "ben"
        XCTAssertEqual(card(over).status, "Ben won round 2. 3 people are ready to play")
        XCTAssertEqual(card(over, uid: "ben").status, "You won round 2! 3 people are ready to play")
        let ended = card(over, isFinished: true)
        XCTAssertEqual(ended.action, GameCardState.seeResults)
        XCTAssertEqual(ended.scores.count, 2)
    }
}

/// A server whose clock is a day ahead of the device's.
private let serverAhead = 86_400_000

@MainActor
private final class FakeBombServer: WordBombPlaying {
    var game = TriviaGame(playerIds: ["ben"], bomb: BombState(circle: ["ben"])) { didSet { onChange?(game) } }
    var onChange: ((TriviaGame) -> Void)?
    var asked: [BombAction] = []
    var failure: GameFailure?
    var problem: BombProblem?
    var delay = 0

    func change(_ edit: (inout BombState) -> Void) {
        var bomb = game.bomb!
        edit(&bomb)
        game.bomb = bomb
    }

    /// A fuse from now.
    func burn(_ uid: String, turn: Int, for length: Int) {
        let now = ServerClock.uptime() + serverAhead
        change {
            $0.round = 1
            $0.turn = turn
            $0.players = ["ann", "ben"]
            $0.lives = ["ann": 3, "ben": 3]
            $0.usedWords = ["stone"]
            $0.current = BombTurn(uid: uid, combo: "st", startsAt: now, endsAt: now + length)
        }
    }

    func count(_ action: BombAction) -> Int { asked.filter { $0 == action }.count }

    func playWordBomb(chatId: String, gameId: String, action: BombAction) async throws -> BombReply {
        asked.append(action)
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        if let failure { throw failure }
        switch action {
        case .join: change { if !$0.circle.contains("ann") { $0.circle.append("ann") } }
        case .leave: change { $0.circle.removeAll { $0 == "ann" } }
        default: break
        }
        return BombReply(now: ServerClock.uptime() + serverAhead, problem: problem)
    }
}

@MainActor
final class WordBombPlayTests: XCTestCase {
    private let server = FakeBombServer()

    private func open(retry: Int = 40, slow: Int = 600, seen: Int = 60_000) -> WordBombPlay {
        let play = WordBombPlay(
            chatId: "chat1", gameId: "game1", uid: "ann", server: server,
            timing: .init(grace: 30, nextDevice: 5, retry: retry, seen: seen, slow: slow), deviceTime: 0
        )
        server.onChange = { [weak play] in play?.changed($0) }
        play.changed(server.game)
        return play
    }

    private func wait(_ what: String = "", until condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), what)
    }

    private func settle(_ milliseconds: Int = 60) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    func testHavingItOpenIsWhatCounts() async {
        let play = open()
        await settle()
        XCTAssertEqual(server.asked, [])
        play.setHere(true)
        await play.presence?.value
        XCTAssertEqual(server.asked, [.join])
        XCTAssertEqual(server.game.bomb?.circle, ["ben", "ann"])
        XCTAssertLessThan(abs(play.now - ServerClock.uptime() - serverAhead), 50)
        play.setHere(false)
        play.setHere(true)
        play.setHere(false)
        await play.presence?.value
        // Only how it ended up.
        XCTAssertEqual(server.asked, [.join, .leave])
        XCTAssertEqual(server.game.bomb?.circle, ["ben"])
        play.setHere(true)
        await play.presence?.value
        XCTAssertEqual(server.asked, [.join, .leave, .join])
    }

    func testLeavingWhileJoiningEndsOutside() async {
        server.delay = 30
        let play = open()
        play.setHere(true)
        await settle(5)
        play.setHere(false)
        await play.presence?.value
        XCTAssertEqual(server.asked, [.join, .leave])
        XCTAssertEqual(server.game.bomb?.circle, ["ben"])
    }

    func testJoinsAgainAfterBeingTakenOut() async {
        let play = open()
        play.setHere(true)
        await play.presence?.value
        server.change {
            $0.circle = ["ben"]
            $0.turn = 9
        }
        await play.presence?.value
        XCTAssertEqual(server.count(.join), 2)
        XCTAssertEqual(server.game.bomb?.circle, ["ben", "ann"])
    }

    func testAFullGameIsAskedOnlyOnce() async {
        server.failure = .refused(.full)
        let play = open()
        play.setHere(true)
        await play.presence?.value
        XCTAssertEqual(play.session.problem, GameFailure.refused(.full).message)
        server.change { $0.turn = 5 }
        await settle()
        XCTAssertEqual(server.asked, [.join])
    }

    func testJoinsOnceThereIsAConnection() async {
        server.failure = .offline
        let play = open()
        play.setHere(true)
        await wait { self.server.asked.count >= 2 }
        XCTAssertEqual(play.session.problem, GameFailure.offline.message)
        server.failure = nil
        await play.presence?.value
        XCTAssertNil(play.session.problem)
        XCTAssertEqual(server.game.bomb?.circle, ["ben", "ann"])
    }

    func testASlowFirstReplyIsFollowedByAnother() async {
        server.delay = 30
        let play = open(slow: 10)
        play.setHere(true)
        await play.presence?.value
        await settle()
        XCTAssertEqual(server.asked, [.join, .join])
    }

    func testSaysWhenTheFuseHasBurnedDown() async {
        let play = open()
        play.setHere(true)
        await play.presence?.value
        server.burn("ann", turn: 1, for: 200)
        await settle(100)
        XCTAssertEqual(server.count(.boom(turn: 1)), 0)
        // The reply said nothing changed, so again until it does.
        await wait { self.server.count(.boom(turn: 1)) >= 2 }
        server.burn("ben", turn: 2, for: 300)
        let first = server.count(.boom(turn: 1))
        play.setHere(false)
        await settle(500)
        XCTAssertEqual(server.count(.boom(turn: 1)), first)
        XCTAssertEqual(server.count(.boom(turn: 2)), 0)
    }

    func testTheRightTimeCorrectsAWaitThatHasBegun() async {
        // Opened in the middle of a round, with a clock that is a day behind.
        server.burn("ben", turn: 1, for: 100)
        let play = open()
        play.setHere(true)
        await wait { self.server.count(.boom(turn: 1)) > 0 }
        play.setHere(false)
    }

    func testSendsAWordOnlyInTurn() async {
        let play = open()
        play.setHere(true)
        await play.presence?.value
        server.burn("ben", turn: 1, for: 60_000)
        play.type("station")
        play.send()
        await settle()
        XCTAssertEqual(server.asked, [.join])

        server.burn("ann", turn: 2, for: 60_000)
        XCTAssertEqual(play.session.typed, "")
        play.type("winter")
        play.send()
        XCTAssertEqual(play.session.problem, "WINTER doesn't have ST in it")
        play.type("Stone")
        XCTAssertNil(play.session.problem)
        play.send()
        XCTAssertEqual(play.session.problem, "STONE was already used this round")
        XCTAssertEqual(play.session.refusals, 2)
        await settle()
        XCTAssertEqual(server.asked, [.join])

        server.problem = .notAWord
        play.type(" Stzz ")
        play.send()
        play.send()
        await wait { !play.session.isSending }
        XCTAssertEqual(server.asked, [.join, .word(turn: 2, word: "stzz")])
        XCTAssertEqual(play.session.problem, "STZZ isn't in the word list")

        server.problem = nil
        play.type("station")
        play.send()
        await wait { self.server.asked.count == 3 }
        XCTAssertTrue(play.session.isSending)
        server.burn("ben", turn: 3, for: 60_000)
        XCTAssertEqual(play.session.typed, "")
        XCTAssertFalse(play.session.isSending)
        play.setHere(false)
    }

    func testSaysItIsStillThereUntilTheFirstRound() async {
        let play = open(seen: 30)
        play.setHere(true)
        await wait { self.server.count(.join) >= 3 }
        // Taken out after a while without a connection.
        server.change { $0.circle = ["ben"] }
        await wait { self.server.game.bomb?.circle == ["ben", "ann"] }
        server.burn("ben", turn: 1, for: 60_000)
        await settle(20)
        let count = server.count(.join)
        await settle(120)
        XCTAssertEqual(server.count(.join), count)
        play.setHere(false)
        await play.presence?.value
        XCTAssertEqual(server.asked.last, .leave)
    }

    func testStartsARoundOnce() async {
        let play = open()
        play.setHere(true)
        await play.presence?.value
        server.delay = 20
        play.start()
        play.start()
        await wait { !play.session.isStarting }
        XCTAssertEqual(server.count(.start), 1)
        server.failure = .refused(.needsPlayers)
        play.start()
        await wait { !play.session.isStarting }
        XCTAssertEqual(play.session.problem, GameFailure.refused(.needsPlayers).message)
        server.failure = .refused(.deleted)
        play.start()
        await wait { !play.session.isStarting }
        XCTAssertTrue(play.session.isDeleted)
    }
}
