import SwiftUI
import XCTest
@testable import Circumvent

final class WordHuntTests: XCTestCase {
    private static func json(_ file: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/\(file)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// The examples the functions are tested against too.
    private func example(_ path: String...) throws -> [String: Any] {
        try (["wordHunt"] + path).reduce(try Self.json("gameContract.json")) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
    }

    private func entry(_ json: [String: Any]) throws -> WordHuntEntry {
        try JSONDecoder().decode(WordHuntEntry.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func encoded(_ value: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]
    /// s t a r / e l i n / d qu o g / e a r t
    private let grid = FakeHuntServer.grid
    private var defaults: UserDefaults!
    private let suite = "WordHuntTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: The same rules as on the server

    func testFindsTheSameWordsAsTheServer() throws {
        let dictionary = WordHunt.dictionary()
        XCTAssertGreaterThan(dictionary.count, 1_000_000, "The word list is in the app")
        let grids = try XCTUnwrap(try Self.json("wordHunt.json")["grids"] as? [[String: Any]])
        XCTAssertFalse(grids.isEmpty)
        for example in grids {
            let grid = try XCTUnwrap(HuntGrid(tiles: try XCTUnwrap(example["grid"] as? [String])))
            let words = try XCTUnwrap(example["words"] as? [String])
            XCTAssertEqual(grid.words(in: dictionary).sorted(), words.sorted())
            XCTAssertEqual(WordHunt.score(of: words), example["points"] as? Int)
        }
    }

    func testPoints() {
        XCTAssertEqual(
            ["", "at", "ate", "late", "quilt", "quilts", "tequila", "question", "elongations"].map(WordHunt.points),
            [0, 0, 100, 400, 800, 1400, 1800, 2200, 2200]
        )
    }

    func testOddWordListsAndGrids() {
        XCTAssertEqual(grid.words(in: Data("star\r\n\nSTAR\nstar's\nquilt".utf8)), ["quilt"])
        XCTAssertEqual(grid.words(in: Data()), [])
        XCTAssertNil(HuntGrid(tiles: ["a"]))
        XCTAssertNil(HuntGrid(tiles: Array(repeating: "", count: 16)))
        XCTAssertNil(HuntGrid(tiles: Array(repeating: "A", count: 16)))
    }

    func testNeighbors() {
        XCTAssertEqual((0..<16).filter { HuntGrid.areNeighbors(5, $0) }, [0, 1, 2, 4, 6, 8, 9, 10])
        XCTAssertEqual((0..<16).filter { HuntGrid.areNeighbors(3, $0) }, [2, 6, 7], "Not the start of the next row")
    }

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .wordHunt)),
            try example("startGame", "request") as NSDictionary
        )
        let words = ["star", "quilt", "tequila", "nit"]
        XCTAssertEqual(
            try encoded(GameRepository.WordsRequest(
                chatId: "chat1", gameId: "game1", words: words, score: WordHunt.score(of: words)
            )),
            try example("submitGame", "request") as NSDictionary
        )
    }

    func testDecodesReplies() throws {
        XCTAssertEqual(try entry(example("joinGame", "replyBeforePlaying")), .start(grid, msLeft: 90_000))
        guard case .result(let result) = try entry(example("joinGame", "replyAfterPlaying")) else { return XCTFail("Not a result") }
        XCTAssertEqual(result.score, 3100)
        XCTAssertEqual(result.words, ["star", "quilt", "tequila", "nit"])
        XCTAssertEqual(result.bestWords, ["ann": "tequila", "ben": "rate"])
        XCTAssertTrue(result.finished)
        guard case .result(let sent) = try entry(example("submitGame", "reply")) else { return XCTFail("Not a result") }
        XCTAssertFalse(sent.finished)
        XCTAssertThrowsError(try entry(["grid": ["a"], "msLeft": 90_000]))
    }

    func testDecodesDocuments() throws {
        XCTAssertEqual(TriviaGame(data: try example("openGame")), TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"]))
        XCTAssertEqual(GameResults(data: try example("newResults")), .wordHunt(.init(scores: [:], bestWords: [:])))
        XCTAssertEqual(
            GameResults(data: try example("results")),
            .wordHunt(.init(scores: ["ann": 3100, "ben": 500], bestWords: ["ann": "tequila", "ben": "rate"]))
        )
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .wordHunt(gameId: "game1"))
        XCTAssertEqual(MessageHelpers.previewText(for: message), "Word Rush")
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
    }

    func testResultWordsMatchTheServer() throws {
        let texts = try example("resultTexts")
        for (key, names, score) in [("one", ["Ann"], 4200), ("two", ["Ann", "Ben"], 4200), ("three", ["Ann", "Ben", "Cat"], 900)] {
            XCTAssertEqual(WordHuntText.winner(names: names, score: score), texts[key] as? String, key)
        }
    }

    func testCard() {
        func state(_ game: TriviaGame, _ results: WordHuntResults? = nil) -> GameCardState {
            let followed = FollowedGame(game: game, results: results.map(GameResults.wordHunt))
            return GameCardState(followed, mode: .wordHunt, uid: "ann") { self.names[$0] }
        }
        XCTAssertEqual(state(TriviaGame()), GameCardState(status: "Nobody has finished yet", action: "Play"))
        XCTAssertEqual(state(TriviaGame(playerIds: ["ann"])).action, "Continue")
        let waiting = state(TriviaGame(playerIds: ["ann"], playedIds: ["ann"]), .init(scores: ["ann": 100], bestWords: ["ann": "ate"]))
        XCTAssertEqual(waiting.scores, [], "No spoilers before the end")
        let won = state(
            TriviaGame(isFinished: true, playerIds: ["ann", "ben"], playedIds: ["ann", "ben"]),
            .init(scores: ["ann": 0, "ben": 4200], bestWords: ["ben": "tequila"])
        )
        XCTAssertEqual(won.status, "Ben won Word Rush with 4,200 points")
        XCTAssertEqual(won.scores.map(\.name), ["Ben", "Ann"])
        XCTAssertEqual(won.scores.map(\.text), ["4,200", "0"])
        XCTAssertEqual(won.scores.map(\.detail), ["Longest word: TEQUILA", nil])
        XCTAssertEqual(won.scores[0].spoken, "4,200 points, longest word tequila")
    }

    func testTimeText() {
        XCTAssertEqual([90, 65, 9, 0].map(WordHuntText.time), ["1:30", "1:05", "0:09", "0:00"])
    }

    // MARK: The finger

    private func middle(_ tile: Int) -> CGPoint {
        CGPoint(x: Double(HuntGrid.column(tile)) + 0.5, y: Double(HuntGrid.row(tile)) + 0.5)
    }

    @MainActor
    func testSwipeTakesTheTilesOnTheWay() {
        let trace = HuntTrace()
        trace.move(to: middle(0))
        // Too fast for the screen to see it on tile 5.
        trace.move(to: middle(10))
        XCTAssertEqual(trace.path, [0, 5, 10])
        trace.move(to: middle(5))
        XCTAssertEqual(trace.path, [0, 5], "Going back takes the last one away")
        trace.move(to: middle(6))
        trace.move(to: middle(5))
        trace.move(to: middle(4))
        XCTAssertEqual(trace.path, [0, 5, 4])
        trace.move(to: middle(0))
        XCTAssertEqual(trace.path, [0, 5, 4], "Each tile once")
        XCTAssertEqual(trace.release(), [0, 5, 4])
        XCTAssertEqual(trace.path, [])
        XCTAssertNil(trace.release())
    }

    @MainActor
    func testDiagonalSwipeMissesTheTilesBeside() {
        let trace = HuntTrace()
        trace.move(to: middle(0))
        // Not quite straight.
        trace.move(to: CGPoint(x: 1.08, y: 0.95))
        trace.move(to: middle(5))
        XCTAssertEqual(trace.path, [0, 5])
        trace.move(to: CGPoint(x: -3, y: 9))
        XCTAssertEqual(trace.path.first, 0, "Off the board is fine")
    }

    @MainActor
    func testTappingTilesOneByOne() {
        let trace = HuntTrace()
        func tap(_ tile: Int) -> [Int]? {
            trace.move(to: middle(tile))
            return trace.release()
        }
        XCTAssertNil(tap(0))
        XCTAssertNil(tap(1))
        XCTAssertNil(tap(2))
        XCTAssertEqual(trace.path, [0, 1, 2])
        XCTAssertEqual(tap(2), [0, 1, 2])
        XCTAssertNil(tap(0))
        XCTAssertNil(tap(15))
        XCTAssertEqual(trace.path, [15], "Too far away, so it starts a new word")
        XCTAssertNil(trace.tap(14))
        XCTAssertEqual(trace.tap(14), [15, 14])
    }

    @MainActor
    func testTouchThatWasTakenAway() {
        let trace = HuntTrace()
        trace.move(to: middle(0))
        trace.move(to: middle(1))
        let touch = trace.touch
        trace.cancel(touch: touch)
        XCTAssertEqual(trace.path, [])
        XCTAssertNil(trace.release())
        trace.move(to: middle(4))
        trace.cancel(touch: touch)
        XCTAssertEqual(trace.path, [4], "Only that touch")
    }

    // MARK: Keeping words

    func testWordsAreKeptForEachPersonAndGameUntilTheyAreOld() {
        let now = Date()
        let ann = HuntWordStore(defaults: defaults, uid: "ann", gameId: "game1")
        let ben = HuntWordStore(defaults: defaults, uid: "ben", gameId: "game1")
        ann.save(["star"], now: now.addingTimeInterval(-4 * 86_400))
        ben.save(["nit"], now: now)
        XCTAssertEqual(ann.words, [])
        ann.save(["star"], now: now)
        XCTAssertEqual([ann.words, ben.words], [["star"], ["nit"]])
        ann.clear()
        XCTAssertEqual([ann.words, ben.words], [[], ["nit"]])
    }

    // MARK: Playing

    private var store: HuntWordStore { HuntWordStore(defaults: defaults, uid: "ann", gameId: "game1") }

    @MainActor
    private func open(_ server: FakeHuntServer, today: TodaysGame? = nil) -> WordHuntPlay {
        .open(chatId: "chat1", gameId: "game1", server: server, saved: store, today: today)
    }

    @MainActor
    private func content(_ play: WordHuntPlay, _ followed: FollowedGame? = FollowedGame(game: TriviaGame())) -> WordHuntContent {
        WordHuntContent(play: play, followed: followed, uid: "ann", name: { self.names[$0] })
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    /// Paths of words in the grid.
    private let star = [0, 1, 2, 3], air = [2, 6, 3], notAWord = [0, 4, 8]

    @MainActor
    func testPlaysFromTheFirstWordToTheResult() async {
        let server = FakeHuntServer(msLeft: 1500)
        let play = open(server)
        XCTAssertEqual(content(play), .ready(.init(played: "Nobody has finished yet", canPlay: true)))
        play.enter(star)
        XCTAssertNil(play.attempt, "Not before Play")
        play.play()
        play.play()
        await waitUntil { play.phase == .hunting }
        XCTAssertEqual(server.joins, 1)
        XCTAssertEqual(content(play), .hunting)
        XCTAssertTrue((1...2).contains(play.secondsLeft))
        play.enter(star)
        XCTAssertEqual(play.attempt, HuntAttempt(word: "star", verdict: .found, number: 1))
        play.enter(star)
        XCTAssertEqual(play.attempt?.verdict, .repeated)
        play.enter([0, 1])
        XCTAssertEqual(play.attempt?.verdict, .tooShort)
        play.enter(notAWord)
        XCTAssertEqual(play.attempt, HuntAttempt(word: "sed", verdict: .notAWord, number: 4))
        play.enter([0])
        XCTAssertEqual(play.attempt?.number, 4, "A single tile is no try")
        play.enter(air)
        XCTAssertEqual(play.words, ["star", "air"])
        XCTAssertEqual(play.score, 500)
        XCTAssertEqual(store.words, ["star", "air"])

        await waitUntil { play.phase == .results }
        play.enter(star)
        XCTAssertEqual(server.sent, [["star", "air"]])
        XCTAssertEqual(store.words, [], "Nothing left behind")
        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertEqual(results.own, "You scored 500 points with 2 words")
        XCTAssertEqual(results.status, "1 person has finished. The winner shows here when the game ends.")
        XCTAssertEqual(results.scores.map(\.isWinner), [false], "Others can still play")
        XCTAssertEqual(results.words, ["star", "air"])
        XCTAssertFalse(open(server) === play, "Done with")
    }

    @MainActor
    func testClosingTheScreenDoesntStopTheTime() async {
        let server = FakeHuntServer(msLeft: 1000)
        var play: WordHuntPlay? = open(server)
        play?.play()
        XCTAssertTrue(open(server) === play, "Opening it again goes on with the same one")
        await waitUntil { play?.phase == .hunting }
        play?.enter(star)
        play = nil
        await waitUntil { !server.sent.isEmpty }
        await waitUntil { store.words.isEmpty }
        XCTAssertEqual(server.sent, [["star"]])
    }

    @MainActor
    func testWordsAreSentLaterWhenTheAppWasEnded() async {
        store.save(["star", "nonsense"])
        let server = FakeHuntServer(msLeft: 0)
        let play = open(server)
        play.play()
        await waitUntil { play.phase == .results }
        XCTAssertEqual(server.sent, [["star"]])
    }

    @MainActor
    func testWordsThatWerentSentCanBeSentAgain() async {
        store.save(["star"])
        let server = FakeHuntServer(msLeft: 0)
        server.failures = [.offline, .offline]
        let play = open(server)
        play.play()
        await waitUntil { play.errorText != nil }
        XCTAssertEqual(content(play), .sendFailed(GameFailure.offline.message))
        play.retrySending()
        await waitUntil { server.sent.count == 2 && play.errorText != nil }
        XCTAssertEqual(store.words, ["star"])

        let later = open(server)
        XCTAssertFalse(later === play)
        later.play()
        await waitUntil { later.phase == .results }
        XCTAssertEqual(server.sent, [["star"], ["star"], ["star"]])
    }

    @MainActor
    func testJoiningThatFailsCanBeTriedAgain() async {
        let server = FakeHuntServer(msLeft: 60_000)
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
        store.save(["star"])
        let server = FakeHuntServer(msLeft: 0)
        server.failures = [.refused(.ended)]
        let play = open(server)
        play.play()
        await waitUntil { play.phase == .results }
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben"]),
            results: .wordHunt(.init(scores: ["ben": 1200], bestWords: ["ben": "late"]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "This game ended before your words were sent, so you're not in the scores.")
        XCTAssertNil(results.own)
        XCTAssertEqual(results.status, "Ben won Word Rush with 1,200 points")
        XCTAssertEqual(store.words, [])

        let other = FakeHuntServer(msLeft: 800)
        let deleted = open(other)
        deleted.play()
        await waitUntil { deleted.phase == .hunting }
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
        guard case .ready(let ready) = content(open(FakeHuntServer(msLeft: 0), today: .started)) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.notice, "Today's Word Rush is already in this chat.")
        let followed = FollowedGame(
            game: TriviaGame(playerIds: ["ann"], playedIds: ["ann"]),
            results: .wordHunt(.init(scores: ["ann": 100], bestWords: ["ann": "ate"]))
        )
        guard case .results(let results) = content(open(FakeHuntServer(msLeft: 0), today: .played), followed) else {
            return XCTFail("Not results")
        }
        XCTAssertEqual(results.notice, "Today's Word Rush is already played — come back tomorrow.")
        XCTAssertEqual(results.own, "You scored 100 points")
    }

    // MARK: Pictures

    /// Keeps pictures of the game with the test results.
    @MainActor
    func testPictures() async throws {
        let play = WordHuntPlay(chatId: "chat1", gameId: "game1", server: FakeHuntServer(msLeft: 3000), saved: store)
        play.play()
        await waitUntil { play.phase == .hunting }
        for path in [star, air, [9, 6, 5, 1]] { play.enter(path) }
        let results = WordHuntContent.Results(
            own: "You scored 500 points with 2 words", status: "Ben won Word Rush with 4,200 points",
            scores: WordHuntText.scores(
                playedIds: ["ann", "ben"],
                results: .init(scores: ["ann": 500, "ben": 4200], bestWords: ["ann": "star", "ben": "tequila"]),
                name: { self.names[$0] }
            ),
            words: ["star", "air"]
        )
        let ready = WordHuntContent.Ready(played: "Nobody has finished yet", canPlay: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for style in [UIUserInterfaceStyle.light, .dark] {
            for (name, content) in [("ready", WordHuntContent.ready(ready)), ("hunting", .hunting), ("results", .results(results))] {
                let window = UIWindow(windowScene: scene)
                window.overrideUserInterfaceStyle = style
                window.rootViewController = UIHostingController(rootView: WordHuntScreen(content: content, play: play))
                window.makeKeyAndVisible()
                try await Task.sleep(for: .milliseconds(400))
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                window.isHidden = true
                let attachment = XCTAttachment(image: image)
                attachment.name = "word-hunt-\(name)-\(style == .dark ? "dark" : "light")"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        await waitUntil { play.phase == .results }
    }
}

/// Counts every word like the server. Its letters are those of the examples.
final class FakeHuntServer: WordHuntPlaying, @unchecked Sendable {
    static let grid = HuntGrid(tiles: ["s", "t", "a", "r", "e", "l", "i", "n", "d", "qu", "o", "g", "e", "a", "r", "t"])!

    private let msLeft: Double
    var failures: [GameFailure] = []
    var joinFailure: GameFailure?
    private(set) var joins = 0
    private(set) var sent: [[String]] = []

    init(msLeft: Double) { self.msLeft = msLeft }

    @MainActor
    func joinWordHunt(chatId: String, gameId: String) async throws -> WordHuntEntry {
        joins += 1
        if let joinFailure { throw joinFailure }
        return .start(Self.grid, msLeft: msLeft)
    }

    @MainActor
    func submitWordHunt(chatId: String, gameId: String, words: [String], score: Int) async throws -> WordHuntResult {
        sent.append(words)
        if !failures.isEmpty { throw failures.removeFirst() }
        return WordHuntResult(
            score: WordHunt.score(of: words), words: words, scores: ["ann": WordHunt.score(of: words)],
            bestWords: words.max { $0.count < $1.count }.map { ["ann": $0] } ?? [:], finished: false
        )
    }
}
