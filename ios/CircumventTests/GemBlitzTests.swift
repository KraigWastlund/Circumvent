import SwiftUI
import XCTest
@testable import Circumvent

final class GemBlitzTests: XCTestCase {
    private static func json(_ file: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/\(file)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// The examples the functions are tested against too.
    private func example(_ path: String...) throws -> [String: Any] {
        try (["gemBlitz"] + path).reduce(try Self.json("gameContract.json")) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
    }

    private func entry(_ path: String...) throws -> GemBlitzEntry {
        let json = try (["gemBlitz"] + path).reduce(try Self.json("gameContract.json")) {
            try XCTUnwrap($0[$1] as? [String: Any], $1)
        }
        return try JSONDecoder().decode(GemBlitzEntry.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func encoded(_ value: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]
    private var defaults: UserDefaults!
    private let suite = "GemBlitzTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: The same game as on the server

    private struct Games: Decodable {
        struct Game: Decodable {
            struct Turn: Decodable {
                var score: Int
                var cascades: Int
                var board: [Int]
            }

            var seed: UInt32
            var start: [Int]
            var moves: [Int]
            var turns: [Turn]
        }

        struct Single: Decodable {
            struct Special: Decodable {
                var cell: Int
                var gem: Int
            }

            struct First: Decodable {
                var cleared: [Int]
                var specials: [Special]
                var points: Int
            }

            var about: String
            var seed: UInt32
            var start: [Int]
            var move: Int
            var first: First
            var score: Int
            var board: [Int]
        }

        var games: [Game]
        var turns: [Single]
        var reshuffles: [Game]
    }

    private func games() throws -> Games {
        try JSONDecoder().decode(
            Games.self, from: JSONSerialization.data(withJSONObject: try Self.json("gemBlitz.json"))
        )
    }

    func testPlaysWholeGamesLikeTheServer() throws {
        let examples = try games()
        for (index, example) in (examples.games + examples.reshuffles).enumerated() {
            let isOwnBoard = index < examples.games.count
            var game = GemGame(seed: example.seed, board: isOwnBoard ? nil : example.start.map(Gem.init(code:)))
            XCTAssertEqual(game.board.map(\.code), example.start, "\(example.seed)")
            for (move, expected) in zip(example.moves, example.turns) {
                let before = game.board
                let turn = try XCTUnwrap(game.play(move))
                XCTAssertEqual(turn.steps.count, expected.cascades)
                XCTAssertEqual(game.score, expected.score)
                XCTAssertEqual(game.board.map(\.code), expected.board)
                if !turn.wasReshuffled { XCTAssertEqual(shown(turn, move: move, on: before), game.board) }
            }
            XCTAssertEqual(game.movesLeft, 0)
            if isOwnBoard { XCTAssertEqual(GemGame(seed: example.seed, moves: example.moves), game) }
        }
        var stuck = GemGame(seed: examples.reshuffles[0].seed, board: examples.reshuffles[0].start.map(Gem.init(code:)))
        XCTAssertEqual(stuck.play(examples.reshuffles[0].moves[0])?.wasReshuffled, true)
    }

    /// Follows the drops the way the screen does.
    private func shown(_ turn: GemGame.Turn, move: Int, on start: [Gem]) -> [Gem] {
        var board: [Gem?] = start
        let cells = GemGame.cells(of: move)!
        board.swapAt(cells.first, cells.second)
        for step in turn.steps {
            step.cleared.forEach { board[$0] = nil }
            step.specials.forEach { board[$0] = $1 }
            step.drops.forEach { drop in if let from = drop.from { board[from] = nil } }
            for drop in step.drops {
                XCTAssertGreaterThan(drop.rows, 0)
                board[drop.to] = drop.gem
            }
        }
        return board.compactMap { $0 }
    }

    func testClearsAndLeavesTheSameAsTheServer() throws {
        for example in try games().turns {
            var game = GemGame(seed: example.seed, board: example.start.map(Gem.init(code:)))
            let first = try XCTUnwrap(game.play(example.move)?.steps.first, example.about)
            XCTAssertEqual(first.cleared, example.first.cleared, example.about)
            XCTAssertEqual(first.points, example.first.points, example.about)
            XCTAssertEqual(
                first.specials.mapValues(\.code),
                Dictionary(uniqueKeysWithValues: example.first.specials.map { ($0.cell, $0.gem) }), example.about
            )
            XCTAssertEqual(game.score, example.score, example.about)
            XCTAssertEqual(game.board.map(\.code), example.board, example.about)
        }
    }

    func testMoves() {
        XCTAssertEqual(GemGame.move(from: 0, to: 1), 0)
        XCTAssertEqual(GemGame.move(from: 1, to: 0), 0)
        XCTAssertEqual(GemGame.move(from: 10, to: 2), 5)
        XCTAssertNil(GemGame.move(from: 7, to: 8), "The end of a row isn't next to the start of the next one")
        XCTAssertNil(GemGame.move(from: 0, to: 9))
        XCTAssertNil(GemGame.move(from: 3, to: 3))
        for move in [-1, 128, 14, 113] { XCTAssertNil(GemGame.cells(of: move)) }

        var game = GemGame(seed: 1)
        let before = game
        let refused = (0..<128).first { !GemGame.isAllowed($0, on: game.board) }!
        XCTAssertNil(game.play(refused))
        XCTAssertEqual(game, before)
        XCTAssertNil(GemGame(seed: 1, moves: [refused]))
    }

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .gemBlitz)),
            try example("startGame", "request") as NSDictionary
        )
        let request = try example("submitGame", "request")
        let moves = try XCTUnwrap(request["moves"] as? [Int])
        let game = try XCTUnwrap(GemGame(seed: 20_261_225, moves: moves))
        XCTAssertEqual(
            try encoded(GameRepository.MovesRequest(chatId: "chat1", gameId: "game1", moves: game.moves, score: game.score)),
            request as NSDictionary
        )
    }

    func testDecodesReplies() throws {
        XCTAssertEqual(try entry("joinGame", "replyBeforePlaying"), .seed(20_261_225))
        guard case .result(let result) = try entry("joinGame", "replyAfterPlaying") else { return XCTFail("Not a result") }
        XCTAssertEqual(result.scores["ben"], 2960)
        XCTAssertTrue(result.finished)
        XCTAssertEqual(try entry("submitGame", "reply"), .result(.init(score: result.score, scores: ["ann": result.score], finished: false)))
        let largest = try JSONDecoder().decode(GemBlitzEntry.self, from: Data(#"{"seed": 4294967295}"#.utf8))
        XCTAssertEqual(largest, .seed(.max))
    }

    func testDecodesDocuments() throws {
        XCTAssertEqual(TriviaGame(data: try example("openGame")), TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"]))
        XCTAssertEqual(GameResults(data: try example("newResults")), .gemBlitz(.init(scores: [:])))
        XCTAssertEqual(GameResults(data: try example("results"))?.gemBlitz?.scores["ben"], 2960)
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .gemBlitz(gameId: "game1"))
        XCTAssertEqual(MessageHelpers.previewText(for: message), "Gem Blitz")
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
    }

    func testResultWordsMatchTheServer() throws {
        let texts = try example("resultTexts")
        for (key, names, score) in [("one", ["Ann"], 4520), ("two", ["Ann", "Ben"], 4520), ("three", ["Ann", "Ben", "Cat"], 980)] {
            XCTAssertEqual(GemBlitzText.winner(names: names, score: score), texts[key] as? String, key)
        }
    }

    func testCard() {
        func state(_ game: TriviaGame, _ scores: [String: Int]? = nil) -> GameCardState {
            let results = scores.map { GameResults.gemBlitz(GemBlitzResults(scores: $0)) }
            return GameCardState(FollowedGame(game: game, results: results), mode: .gemBlitz, uid: "ann") { self.names[$0] }
        }
        XCTAssertEqual(state(TriviaGame()), GameCardState(status: "Nobody has finished yet", action: "Play"))
        XCTAssertEqual(state(TriviaGame(playerIds: ["ann"])).action, "Continue")
        let finished = TriviaGame(isFinished: true, playerIds: ["ann", "ben"], playedIds: ["ann", "ben"])
        let won = state(finished, ["ann": 980, "ben": 4520])
        XCTAssertEqual(won.status, "Ben won Gem Blitz with 4,520 points")
        XCTAssertEqual(won.scores.map(\.name), ["Ben", "Ann"])
        XCTAssertEqual(won.scores.map(\.text), ["4,520", "980"])
    }

    // MARK: Keeping moves

    func testMovesAreKeptForEachPersonAndGameUntilTheyAreOld() {
        let now = Date()
        let ann = GemMoveStore(defaults: defaults, uid: "ann", gameId: "game1")
        let ben = GemMoveStore(defaults: defaults, uid: "ben", gameId: "game1")
        ann.save([1, 2], now: now.addingTimeInterval(-4 * 86_400))
        ben.save([3], now: now)
        XCTAssertEqual(ann.moves, [])
        ann.save([1, 2], now: now)
        XCTAssertEqual([ann.moves, ben.moves], [[1, 2], [3]])
        ann.clear()
        XCTAssertEqual([ann.moves, ben.moves], [[], [3]])
    }

    // MARK: Playing

    @MainActor
    private func open(_ server: FakeGemServer, today: TodaysGame? = nil) -> GemBlitzPlay {
        GemBlitzPlay(
            chatId: "chat1", gameId: "game1", server: server,
            saved: GemMoveStore(defaults: defaults, uid: "ann", gameId: "game1"), today: today, pace: 0
        )
    }

    @MainActor
    private func content(_ play: GemBlitzPlay, _ followed: FollowedGame? = FollowedGame(game: TriviaGame())) -> GemBlitzContent {
        GemBlitzContent(play: play, followed: followed, uid: "ann", name: { self.names[$0] })
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    /// Makes allowed moves by tapping, and checks that the board shows the game after each.
    @MainActor
    private func make(_ count: Int, _ play: GemBlitzPlay) async {
        for _ in 0..<count {
            let game = play.game!
            let cells = GemGame.cells(of: GemGame.allowedMoves(on: game.board)[0])!
            play.tap(cells.first)
            XCTAssertEqual(play.selected, cells.first)
            play.tap(cells.second)
            await waitUntil { !play.isMoving }
            XCTAssertNil(play.selected)
            XCTAssertEqual(play.score, play.game?.score)
            XCTAssertEqual(play.tiles.sorted { $0.cell < $1.cell }.map(\.gem), play.game?.board)
            XCTAssertEqual(Set(play.tiles.map(\.id)).count, 64)
        }
    }

    @MainActor
    func testPlaysFromTheFirstMoveToTheResult() async {
        let server = FakeGemServer()
        let play = open(server)
        XCTAssertEqual(content(play), .ready(.init(played: "Nobody has finished yet", canPlay: true)))
        play.tap(0)
        XCTAssertNil(play.selected, "Not before Play")
        play.play()
        play.play()
        await waitUntil { play.phase == .playing }
        XCTAssertEqual(server.joins, 1)
        await make(20, play)
        await waitUntil { play.phase == .results }
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertEqual(server.sent[0].count, 20)
        XCTAssertEqual(GemMoveStore(defaults: defaults, uid: "ann", gameId: "game1").moves, [], "Nothing left behind")
        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertEqual(results.own, "You scored \(GemBlitzText.points(play.score))")
        XCTAssertEqual(results.status, "1 person has finished. The winner shows here when the game ends.")
        XCTAssertEqual(results.scores.map(\.isWinner), [false], "Others can still play")
    }

    @MainActor
    func testASwapThatDoesNothingGoesBackAndCostsNoMove() async {
        let play = open(FakeGemServer())
        play.play()
        await waitUntil { play.phase == .playing }
        let refused = (0..<128).first { GemGame.cells(of: $0) != nil && !GemGame.isAllowed($0, on: play.game!.board) }!
        let cells = GemGame.cells(of: refused)!
        play.swipe(cells.first, rows: refused % 2, columns: 1 - refused % 2)
        XCTAssertTrue(play.isMoving)
        await waitUntil { !play.isMoving }
        XCTAssertEqual(play.refusals, 1)
        XCTAssertEqual(play.movesLeft, 20)
        XCTAssertEqual(play.tiles.sorted { $0.cell < $1.cell }.map(\.gem), play.game?.board)
        play.swipe(0, rows: -1, columns: 0)
        XCTAssertFalse(play.isMoving, "Off the board")
        play.tap(0)
        play.tap(20)
        XCTAssertEqual(play.selected, 20, "Too far apart, so it picks the other gem")
        play.tap(20)
        XCTAssertNil(play.selected)
    }

    @MainActor
    func testGoesOnWhereItWasLeft() async {
        let first = open(FakeGemServer())
        first.play()
        await waitUntil { first.phase == .playing }
        await make(3, first)
        let second = open(FakeGemServer())
        second.play()
        await waitUntil { second.phase == .playing }
        XCTAssertEqual(second.game, first.game)
        XCTAssertEqual([second.score, second.movesLeft], [first.score, 17])
    }

    @MainActor
    func testScoreThatWasntSentCanBeSentAgainAlsoLater() async {
        let server = FakeGemServer()
        server.failures = [.offline, .offline]
        let play = open(server)
        play.play()
        await waitUntil { play.phase == .playing }
        await make(20, play)
        await waitUntil { play.errorText != nil }
        XCTAssertEqual(content(play), .sendFailed(GameFailure.offline.message))
        play.retrySending()
        await waitUntil { server.sent.count == 2 && play.errorText != nil }

        let later = open(server)
        later.play()
        await waitUntil { later.phase == .results }
        XCTAssertEqual(server.sent.count, 3)
        XCTAssertEqual(Set(server.sent).count, 1, "The same moves every time")
    }

    @MainActor
    func testEndedOrDeletedWhilePlaying() async {
        let server = FakeGemServer()
        server.failures = [.refused(.ended)]
        let play = open(server)
        play.play()
        await waitUntil { play.phase == .playing }
        await make(20, play)
        await waitUntil { play.phase == .results }
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben"]),
            results: .gemBlitz(.init(scores: ["ben": 1200]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "This game has ended, so your score wasn't counted.")
        XCTAssertNil(results.own)
        XCTAssertEqual(results.status, "Ben won Gem Blitz with 1,200 points")

        server.joinFailure = .refused(.deleted)
        let deleted = open(server)
        deleted.play()
        await waitUntil { deleted.isDeleted }
        XCTAssertEqual(content(deleted), .message("This game was deleted."))
    }

    @MainActor
    func testSaysThatTodaysGameIsAlreadyThere() {
        guard case .ready(let ready) = content(open(FakeGemServer(), today: .started)) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.notice, "Today's Gem Blitz is already in this chat.")
        let followed = FollowedGame(
            game: TriviaGame(playerIds: ["ann"], playedIds: ["ann"]), results: .gemBlitz(.init(scores: ["ann": 60]))
        )
        guard case .results(let results) = content(open(FakeGemServer(), today: .played), followed) else {
            return XCTFail("Not results")
        }
        XCTAssertEqual(results.notice, "Today's Gem Blitz is already played — come back tomorrow.")
        XCTAssertEqual(results.own, "You scored 60 points")
    }

    // MARK: Pictures

    /// Keeps pictures of the board and the other screens with the test results.
    @MainActor
    func testPictures() async throws {
        let play = open(FakeGemServer())
        play.play()
        await waitUntil { play.phase == .playing }
        await make(6, play)
        let special = [
            Gem(color: 0, action: .clearsRow), Gem(color: 1, action: .clearsColumn), Gem(color: 2, action: .bomb),
            Gem(color: 3, action: .bomb), Gem(color: 4, action: .clearsRow), Gem(color: 5, action: .clearsColumn), .colorBomb,
        ]
        for scheme in [ColorScheme.light, .dark] {
            for (name, size) in [("phone", CGSize(width: 393, height: 700)), ("pad", CGSize(width: 1024, height: 1200))] {
                let screen = VStack {
                    GemBlitzScreen(content: .playing, play: play)
                    HStack { ForEach(special, id: \.self) { GemView(gem: $0).frame(width: 44, height: 44) } }
                }
                .frame(width: size.width, height: size.height)
                .background(Color.appBackground)
                .environment(\.colorScheme, scheme)
                let image = try XCTUnwrap(ImageRenderer(content: screen).uiImage)
                let attachment = XCTAttachment(image: image)
                attachment.name = "gem-blitz-\(name)-\(scheme)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}

/// Counts every move like the server. Its seed gives the board of the examples.
final class FakeGemServer: GemBlitzPlaying, @unchecked Sendable {
    static let seed: UInt32 = 20_261_225

    var failures: [GameFailure] = []
    var joinFailure: GameFailure?
    private(set) var joins = 0
    private(set) var sent: [[Int]] = []

    @MainActor
    func joinGemBlitz(chatId: String, gameId: String) async throws -> GemBlitzEntry {
        joins += 1
        if let joinFailure { throw joinFailure }
        return .seed(Self.seed)
    }

    @MainActor
    func submitGemBlitz(chatId: String, gameId: String, moves: [Int], score: Int) async throws -> GemBlitzResult {
        sent.append(moves)
        if !failures.isEmpty { throw failures.removeFirst() }
        let counted = GemGame(seed: Self.seed, moves: moves)?.score ?? 0
        return GemBlitzResult(score: counted, scores: ["ann": counted], finished: false)
    }
}
