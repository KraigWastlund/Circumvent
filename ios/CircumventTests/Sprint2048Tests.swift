import SwiftUI
import XCTest
@testable import Circumvent

final class Sprint2048Tests: XCTestCase {
    private static func json(_ file: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/\(file)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// The examples the functions are tested against too.
    private func example(_ path: String...) throws -> [String: Any] {
        try (["sprint2048"] + path).reduce(try Self.json("gameContract.json")) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
    }

    private func entry(_ json: [String: Any]) throws -> SprintEntry {
        try JSONDecoder().decode(SprintEntry.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func encoded(_ value: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]
    private var defaults: UserDefaults!
    private let suite = "Sprint2048Tests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: The same rules as on the server

    private func games() throws -> [[String: Any]] {
        let games = try XCTUnwrap(try Self.json("sprint2048.json")["games"] as? [[String: Any]])
        XCTAssertFalse(games.isEmpty)
        return games
    }

    private func seed(_ example: [String: Any]) throws -> UInt32 {
        try XCTUnwrap(example["seed"] as? NSNumber).uint32Value
    }

    func testPlaysTheSameGamesAsTheServer() throws {
        for example in try games() {
            var game = SprintGame(seed: try seed(example))
            XCTAssertEqual(game.board, example["start"] as? [Int])
            let moves = try XCTUnwrap(example["moves"] as? [Int])
            let turns = try XCTUnwrap(example["turns"] as? [[String: Any]])
            for (index, move) in moves.enumerated() {
                XCTAssertFalse(game.isOver)
                XCTAssertNotNil(game.play(try XCTUnwrap(SprintMove(rawValue: move))), "Move \(index)")
                if turns.indices.contains(index) {
                    XCTAssertEqual(game.board, turns[index]["board"] as? [Int], "Move \(index)")
                    XCTAssertEqual(game.score, turns[index]["score"] as? Int, "Move \(index)")
                }
            }
            XCTAssertEqual(game.score, example["score"] as? Int)
            XCTAssertEqual(game.topTile, example["topTile"] as? Int)
            XCTAssertTrue(game.isOver)
            XCTAssertEqual(game.moves.map(\.rawValue), moves)
            XCTAssertEqual(SprintGame(seed: try seed(example), moves: moves), game)
        }
    }

    func testSingleMovesAreTheSameAsOnTheServer() throws {
        let singles = try XCTUnwrap(try Self.json("sprint2048.json")["singles"] as? [[String: Any]])
        XCTAssertFalse(singles.isEmpty)
        for example in singles {
            let about = example["about"] as? String ?? ""
            let start = try XCTUnwrap(example["start"] as? [Int])
            var game = SprintGame(seed: try seed(example), board: start)
            _ = game.play(try XCTUnwrap(SprintMove(rawValue: try XCTUnwrap(example["move"] as? Int))))
            XCTAssertEqual(game.board, example["board"] as? [Int], about)
            XCTAssertEqual(game.score, example["score"] as? Int, about)
        }
    }

    func testATurnTellsWhereEveryTileGoes() throws {
        var game = SprintGame(seed: 1, board: [2, 2, 2, 0] + Array(repeating: 0, count: 12))
        let turn = try XCTUnwrap(game.play(.left))
        XCTAssertEqual(turn.slides, [.init(from: 0, to: 0), .init(from: 1, to: 0), .init(from: 2, to: 1)])
        XCTAssertEqual(turn.merged, [0])
        XCTAssertEqual(game.board[turn.added], turn.addedValue)
        XCTAssertEqual(game.score, 4)
    }

    func testAMoveThatDoesNothingChangesNothing() {
        var game = SprintGame(seed: 1, board: [2, 4] + Array(repeating: 0, count: 14))
        let before = game
        XCTAssertNil(game.play(.left))
        XCTAssertNil(game.play(.up))
        XCTAssertEqual(game, before)
    }

    func testALeftGameGoesOnUpToTheFirstMoveThatDoesntFit() {
        let game = SprintGame(seed: 20_261_225)
        XCTAssertEqual(SprintGame(seed: 20_261_225, moves: [9, 1, 2]), game)
    }

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .sprint2048)),
            try example("startGame", "request") as NSDictionary
        )
        let request = try example("submitGame", "request")
        let game = SprintGame(seed: FakeSprintServer.seed, moves: try XCTUnwrap(request["moves"] as? [Int]))
        XCTAssertEqual(
            try encoded(GameRepository.MovesRequest(
                chatId: "chat1", gameId: "game1", moves: game.moves.map(\.rawValue), score: game.score
            )),
            request as NSDictionary
        )
        XCTAssertEqual(game.topTile, 32)
    }

    func testDecodesReplies() throws {
        XCTAssertEqual(try entry(example("joinGame", "replyBeforePlaying")), .start(seed: 20_261_225, msLeft: 180_000))
        XCTAssertEqual(try entry(example("joinGame", "replyAfterPlaying")), .result(.init(
            score: 240, scores: ["ann": 240, "ben": 92], topTiles: ["ann": 32, "ben": 16], finished: true
        )))
        XCTAssertEqual(try entry(example("submitGame", "reply")), .result(.init(
            score: 240, scores: ["ann": 240], topTiles: ["ann": 32], finished: false
        )))
        XCTAssertEqual(try entry(["seed": 4_294_967_295, "msLeft": 0]), .start(seed: .max, msLeft: 0))
    }

    func testDecodesDocuments() throws {
        XCTAssertEqual(TriviaGame(data: try example("openGame")), TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"]))
        XCTAssertEqual(GameResults(data: try example("newResults")), .sprint2048(.init(scores: [:], topTiles: [:])))
        XCTAssertEqual(
            GameResults(data: try example("results")),
            .sprint2048(.init(scores: ["ann": 240, "ben": 92], topTiles: ["ann": 32, "ben": 16])), "Not Gem Blitz"
        )
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .sprint2048(gameId: "game1"))
        XCTAssertEqual(MessageHelpers.previewText(for: message), "2048 Sprint")
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
    }

    func testResultWordsMatchTheServer() throws {
        let texts = try example("resultTexts")
        for (key, names, score) in [("one", ["Ann"], 4520), ("two", ["Ann", "Ben"], 4520), ("three", ["Ann", "Ben", "Cat"], 980)] {
            XCTAssertEqual(SprintText.winner(names: names, score: score), texts[key] as? String, key)
        }
    }

    func testCard() {
        func state(_ game: TriviaGame, _ results: SprintResults? = nil) -> GameCardState {
            let followed = FollowedGame(game: game, results: results.map(GameResults.sprint2048))
            return GameCardState(followed, mode: .sprint2048, uid: "ann") { self.names[$0] }
        }
        XCTAssertEqual(state(TriviaGame()), GameCardState(status: "Nobody has finished yet", action: "Play"))
        XCTAssertEqual(state(TriviaGame(playerIds: ["ann"])).action, "Continue")
        let waiting = state(TriviaGame(playerIds: ["ann"], playedIds: ["ann"]), .init(scores: ["ann": 92], topTiles: ["ann": 16]))
        XCTAssertEqual(waiting.scores, [], "No spoilers before the end")
        let won = state(
            TriviaGame(isFinished: true, playerIds: ["ann", "ben"], playedIds: ["ann", "ben"]),
            .init(scores: ["ann": 980, "ben": 4520], topTiles: ["ann": 64, "ben": 512])
        )
        XCTAssertEqual(won.status, "Ben won 2048 Sprint with 4,520 points")
        XCTAssertEqual(won.scores.map(\.name), ["Ben", "Ann"])
        XCTAssertEqual(won.scores.map(\.topTile), [512, 64])
        XCTAssertEqual(won.scores[0].spoken, "4,520 points, highest tile 512")
    }

    func testSpokenBoard() {
        XCTAssertEqual(
            SprintText.spoken([2, 0, 4, 8] + Array(repeating: 0, count: 12)),
            "Row 1: 2, empty, 4, 8. Row 2: empty, empty, empty, empty. "
                + "Row 3: empty, empty, empty, empty. Row 4: empty, empty, empty, empty."
        )
    }

    func testSwipeDirections() {
        func move(_ x: Double, _ y: Double) -> SprintMove? { SprintMove(CGSize(width: x, height: y), atLeast: 24) }
        XCTAssertEqual([move(30, 5), move(-30, 20), move(3, 40), move(20, -25)], [.right, .left, .down, .up])
        XCTAssertNil(move(23, -23))
    }

    // MARK: Playing

    private var store: GemMoveStore {
        GemMoveStore(defaults: defaults, key: GemMoveStore.sprintKey, uid: "ann", gameId: "game1")
    }

    @MainActor
    private func open(_ server: FakeSprintServer, today: TodaysGame? = nil) -> Sprint2048Play {
        .open(chatId: "chat1", gameId: "game1", server: server, saved: store, today: today)
    }

    @MainActor
    private func content(_ play: Sprint2048Play, _ followed: FollowedGame? = FollowedGame(game: TriviaGame())) -> Sprint2048Content {
        Sprint2048Content(play: play, followed: followed, uid: "ann", name: { self.names[$0] })
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    /// The board as the tiles on the screen show it.
    @MainActor
    private func shown(_ play: Sprint2048Play) -> [Int] {
        play.tiles.reduce(into: Array(repeating: 0, count: 16)) { $0[$1.cell] += $1.value }
    }

    func testMovesAreKeptApartFromGemBlitz() {
        let gems = GemMoveStore(defaults: defaults, uid: "ann", gameId: "game1")
        store.save([1, 2])
        XCTAssertEqual(gems.moves, [])
        gems.save([3])
        XCTAssertEqual(store.moves, [1, 2])
    }

    @MainActor
    func testPlaysUntilTheTimeIsUp() async {
        let server = FakeSprintServer(msLeft: 1500)
        let play = open(server)
        XCTAssertEqual(content(play), .ready(.init(played: "Nobody has finished yet", canPlay: true)))
        play.slide(.left)
        XCTAssertNil(play.game, "Not before Play")
        play.play()
        play.play()
        await waitUntil { play.phase == .playing }
        XCTAssertEqual(server.joins, 1)
        XCTAssertEqual(content(play), .playing)
        XCTAssertTrue((1...2).contains(play.secondsLeft))
        XCTAssertEqual(shown(play), play.game?.board)
        // Faster than the tiles slide.
        for _ in 0..<6 { SprintMove.allCases.forEach(play.slide) }
        let moves = play.game?.moves.map(\.rawValue) ?? []
        XCTAssertGreaterThan(moves.count, 10)
        XCTAssertEqual(store.moves, moves)
        await waitUntil { play.tiles.allSatisfy { !$0.isAbsorbed } && shown(play) == play.game?.board }
        XCTAssertEqual(Set(play.tiles.map(\.id)).count, play.tiles.count)

        await waitUntil { play.phase == .results }
        play.slide(.left)
        XCTAssertEqual(server.sent, [moves])
        XCTAssertEqual(store.moves, [], "Nothing left behind")
        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertEqual(results.own, "You scored \(GemBlitzText.points(play.score))")
        XCTAssertEqual(results.status, "1 person has finished. The winner shows here when the game ends.")
        XCTAssertEqual(results.scores.map(\.isWinner), [false], "Others can still play")
        XCTAssertFalse(open(server) === play, "Done with")
    }

    @MainActor
    func testEndsEarlyWhenNoMoveIsLeft() async throws {
        let example = try XCTUnwrap(try games().first)
        let moves = try XCTUnwrap(example["moves"] as? [Int])
        store.save(moves.dropLast())
        let server = FakeSprintServer(msLeft: 60_000, seed: try seed(example))
        let play = open(server)
        play.play()
        await waitUntil { play.phase == .playing }
        play.slide(try XCTUnwrap(SprintMove(rawValue: try XCTUnwrap(moves.last))))
        XCTAssertEqual(play.phase, .stuck)
        XCTAssertEqual(content(play), .playing, "Still shows the board")
        await waitUntil { play.phase == .results }
        XCTAssertEqual(server.sent, [moves])
        XCTAssertEqual(play.own?.score, example["score"] as? Int)
    }

    @MainActor
    func testClosingTheScreenDoesntStopTheTime() async {
        let server = FakeSprintServer(msLeft: 1000)
        var play: Sprint2048Play? = open(server)
        play?.play()
        XCTAssertTrue(open(server) === play, "Opening it again goes on with the same one")
        await waitUntil { play?.phase == .playing }
        SprintMove.allCases.forEach { play?.slide($0) }
        let moves = store.moves
        play = nil
        await waitUntil { !server.sent.isEmpty }
        await waitUntil { store.moves.isEmpty }
        XCTAssertEqual(server.sent, [moves])
    }

    @MainActor
    func testMovesThatWerentSentCanBeSentAgain() async {
        let moves = [3, 2, 2, 3]
        store.save(moves)
        let server = FakeSprintServer(msLeft: 0)
        server.failures = [.offline, .offline]
        let play = open(server)
        play.play()
        await waitUntil { play.errorText != nil }
        XCTAssertEqual(content(play), .sendFailed(GameFailure.offline.message))
        play.retrySending()
        await waitUntil { server.sent.count == 2 && play.errorText != nil }
        XCTAssertEqual(store.moves, moves)

        // The app was ended.
        let later = open(server)
        XCTAssertFalse(later === play)
        later.play()
        await waitUntil { later.phase == .results }
        XCTAssertEqual(server.sent, [moves, moves, moves])
    }

    @MainActor
    func testJoiningThatFailsCanBeTriedAgain() async {
        let server = FakeSprintServer(msLeft: 60_000)
        server.joinFailure = .offline
        let play = open(server)
        play.play()
        await waitUntil { play.errorText != nil }
        let halfway = FollowedGame(game: TriviaGame(playerIds: ["ann"]))
        XCTAssertEqual(content(play, halfway), .ready(.init(
            played: "Nobody has finished yet", canPlay: true, action: "Continue", errorText: GameFailure.offline.message
        )))
        server.joinFailure = .refused(.deleted)
        play.play()
        await waitUntil { play.isDeleted }
        XCTAssertEqual(content(play), .message("This game was deleted."))
    }

    @MainActor
    func testEndedOrDeletedWhilePlaying() async {
        store.save([3, 2])
        let server = FakeSprintServer(msLeft: 0)
        server.failures = [.refused(.ended)]
        let play = open(server)
        play.play()
        await waitUntil { play.phase == .results }
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben"]),
            results: .sprint2048(.init(scores: ["ben": 1200], topTiles: ["ben": 128]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "This game ended before your score was sent, so you're not in the scores.")
        XCTAssertNil(results.own)
        XCTAssertEqual(results.status, "Ben won 2048 Sprint with 1,200 points")
        XCTAssertEqual(store.moves, [])

        let other = FakeSprintServer(msLeft: 800)
        let deleted = open(other)
        deleted.play()
        await waitUntil { deleted.phase == .playing }
        let card = Message(id: "game1", chatId: "chat1", senderId: "ben", type: .text, text: "", createdAt: Date(), isDeleted: true)
        deleted.followCard { onChange in
            onChange(card)
            return {}
        }
        XCTAssertTrue(deleted.isDeleted)
        try? await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(other.sent, [], "Nothing to send any more")
    }

    @MainActor
    func testSaysThatTodaysGameIsAlreadyThere() {
        guard case .ready(let ready) = content(open(FakeSprintServer(msLeft: 0), today: .started)) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.notice, "Today's 2048 Sprint is already in this chat.")
        let followed = FollowedGame(
            game: TriviaGame(playerIds: ["ann"], playedIds: ["ann"]),
            results: .sprint2048(.init(scores: ["ann": 92], topTiles: ["ann": 16]))
        )
        guard case .results(let results) = content(open(FakeSprintServer(msLeft: 0), today: .played), followed) else {
            return XCTFail("Not results")
        }
        XCTAssertEqual(results.notice, "Today's 2048 Sprint is already played — come back tomorrow.")
        XCTAssertEqual(results.own, "You scored 92 points")
    }

    // MARK: Pictures

    /// Keeps pictures of the game with the test results.
    @MainActor
    func testPictures() async throws {
        let example = try XCTUnwrap(try games().max { ($0["score"] as? Int ?? 0) < ($1["score"] as? Int ?? 0) })
        // A game of its own: this one still runs when the test is over.
        let store = GemMoveStore(defaults: defaults, key: GemMoveStore.sprintKey, uid: "ann", gameId: "pictures")
        store.save(Array(try XCTUnwrap(example["moves"] as? [Int]).dropLast(4)))
        let play = Sprint2048Play(
            chatId: "chat1", gameId: "pictures", server: FakeSprintServer(msLeft: 60_000, seed: try seed(example)), saved: store
        )
        play.play()
        await waitUntil { play.phase == .playing }
        let results = SprintResults(scores: ["ann": 980, "ben": 14_520, "cat": 92], topTiles: ["ann": 64, "ben": 1024, "cat": 16])
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ann", "ben", "cat"], playedIds: ["ann", "ben", "cat"]),
            results: .sprint2048(results)
        )
        let own = Sprint2048Content(
            play: Sprint2048Play(chatId: "chat1", gameId: "game2", server: FakeSprintServer(msLeft: 0), saved: store),
            followed: followed, uid: "ann", name: { self.names[$0] }
        )
        let card = GameCardInfo(
            mode: .sprint2048, state: GameCardState(followed, mode: .sprint2048, uid: "ann") { self.names[$0] }, onOpen: {}
        )
        let ready = Sprint2048Content.ready(.init(played: "Nobody has finished yet", canPlay: true))
        func screen(_ content: Sprint2048Content) -> AnyView {
            AnyView(NavigationStack {
                Sprint2048Screen(content: content, play: play)
                    .navigationTitle(Sprint2048.title)
                    .navigationBarTitleDisplayMode(.inline)
            })
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for style in [UIUserInterfaceStyle.light, .dark] {
            for (name, view) in [
                ("ready", screen(ready)), ("playing", screen(.playing)), ("results", screen(own)),
                ("card", AnyView(GameCardContent(info: card))),
            ] {
                let window = UIWindow(windowScene: scene)
                window.overrideUserInterfaceStyle = style
                window.rootViewController = UIHostingController(rootView: view)
                window.makeKeyAndVisible()
                try await Task.sleep(for: .milliseconds(600))
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                window.isHidden = true
                let attachment = XCTAttachment(image: image)
                attachment.name = "sprint-\(name)-\(style == .dark ? "dark" : "light")"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}

/// Plays the moves again like the server.
final class FakeSprintServer: SprintPlaying, @unchecked Sendable {
    static let seed: UInt32 = 20_261_225

    private let msLeft: Double
    private let seed: UInt32
    var failures: [GameFailure] = []
    var joinFailure: GameFailure?
    private(set) var joins = 0
    private(set) var sent: [[Int]] = []

    init(msLeft: Double, seed: UInt32 = FakeSprintServer.seed) {
        self.msLeft = msLeft
        self.seed = seed
    }

    @MainActor
    func joinSprint(chatId: String, gameId: String) async throws -> SprintEntry {
        joins += 1
        if let joinFailure { throw joinFailure }
        return .start(seed: seed, msLeft: msLeft)
    }

    @MainActor
    func submitSprint(chatId: String, gameId: String, moves: [Int], score: Int) async throws -> SprintResult {
        sent.append(moves)
        if !failures.isEmpty { throw failures.removeFirst() }
        let game = SprintGame(seed: seed, moves: moves)
        XCTAssertEqual(game.moves.count, moves.count, "Every move does something")
        XCTAssertEqual(game.score, score)
        return SprintResult(score: game.score, scores: ["ann": game.score], topTiles: ["ann": game.topTile], finished: false)
    }
}
