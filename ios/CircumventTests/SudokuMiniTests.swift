import XCTest
@testable import Circumvent

final class SudokuMiniTests: XCTestCase {
    /// The examples the functions are tested against too.
    private static func contract() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(all["sudokuMini"] as? [String: Any])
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

    fileprivate static let puzzle = SudokuMini.digits("426503350204510040040000000000000100")!
    fileprivate static let solution = SudokuMini.digits("426513351264513642642351135426264135")!
    private static let empty = puzzle.indices.filter { puzzle[$0] == 0 }
    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: "SudokuMiniTests"))
        defaults.removePersistentDomain(forName: "SudokuMiniTests")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "SudokuMiniTests")
    }

    private func newGame() throws -> SudokuGame { try XCTUnwrap(SudokuGame(puzzle: Self.puzzle)) }

    private func wrongDigit(_ cell: Int) -> Int { Self.solution[cell] % SudokuMini.size + 1 }

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .sudokuMini)),
            try example("startGame", "request") as NSDictionary
        )
        let board = Self.solution.map(String.init).joined()
        XCTAssertEqual(
            try encoded(GameRepository.BoardRequest(chatId: "chat1", gameId: "game1", board: board, mistakes: 1, hints: 1)),
            try example("submitGame", "request") as NSDictionary
        )
    }

    func testDecodesReplies() throws {
        XCTAssertEqual(
            try decoded(SudokuEntry.self, example("joinGame", "replyBeforePlaying")), .puzzle(Self.puzzle, seconds: 0)
        )
        guard case .result(let result) = try decoded(SudokuEntry.self, example("joinGame", "replyAfterPlaying")) else {
            return XCTFail("Not a result")
        }
        XCTAssertEqual(result.results, SudokuResults(data: try example("results")))
        XCTAssertTrue(result.finished)
        let reply = try decoded(GameRepository.BoardReply.self, example("submitGame", "reply"))
        XCTAssertEqual(reply.result.results.seconds, ["ann": 115])
        XCTAssertFalse(reply.result.finished)
    }

    func testDecodesDocuments() throws {
        XCTAssertEqual(
            TriviaGame(data: try example("openGame")), TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"])
        )
        XCTAssertEqual(TriviaGame(data: try example("finishedGame"))?.isFinished, true)
        XCTAssertEqual(GameResults(data: try example("newResults"))?.sudokuMini?.seconds, [:])
        let results = try XCTUnwrap(GameResults(data: try example("results"))?.sudokuMini)
        XCTAssertEqual(results.solution, Self.solution)
        XCTAssertEqual(results.mistakes, ["ann": 1, "ben": 0])
        var broken = try example("results")
        broken["solution"] = "42"
        XCTAssertNil(GameResults(data: broken))
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .sudokuMini(gameId: "game1"))
        XCTAssertEqual(message.gameId, "game1")
        XCTAssertEqual(MessageHelpers.previewText(for: message), try Self.contract()["chatPreview"] as? String)
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
    }

    // MARK: Rules and wording

    func testReadsAndSolvesBoards() {
        XCTAssertEqual(SudokuMini.solve(Self.puzzle), Self.solution)
        XCTAssertNil(SudokuGame(puzzle: [1, 1] + Array(repeating: 0, count: 34)))
        XCTAssertNil(SudokuMini.digits(nil))
        XCTAssertNil(SudokuMini.digits("123"))
        XCTAssertNil(SudokuMini.digits("7" + String(repeating: "0", count: 35)))
        XCTAssertNil(SudokuMini.digits(String(repeating: "0", count: 36) + "x"))
        XCTAssertEqual(SudokuMini.peers[0], [1, 2, 3, 4, 5, 6, 7, 8, 12, 18, 24, 30])
    }

    func testWrongDigitsAndHintsCostTime() throws {
        var game = try newGame()
        let (first, second) = (Self.empty[0], Self.empty[1])
        game.enter(wrongDigit(first), in: first)
        XCTAssertTrue(game.isWrong(first))
        XCTAssertEqual(game.penalty, 10)
        game.enter(wrongDigit(first), in: first)
        XCTAssertEqual(game.digits[first], 0, "The same digit again takes it away")
        XCTAssertEqual(game.mistakes, 1)
        game.enter(Self.solution[first], in: first)
        XCTAssertEqual(game.penalty, 10)
        game.hint(second)
        XCTAssertEqual(game.digits[second], Self.solution[second])
        XCTAssertEqual(game.penalty, 20)

        let before = game
        for cell in [0, first, second] {
            game.enter(wrongDigit(cell), in: cell)
            game.note(1, in: cell)
            game.erase(cell)
            game.hint(cell)
        }
        XCTAssertEqual(game, before, "Right digits stay")
    }

    func testUndoTakesBackDigitsButNoTimeAndNoHint() throws {
        var game = try newGame()
        let (first, second) = (Self.empty[0], Self.empty[1])
        game.enter(wrongDigit(first), in: first)
        game.hint(second)
        game.undo()
        XCTAssertEqual(game.digits[first], 0, "Goes past the hint, which stays")
        XCTAssertEqual(game.digits[second], Self.solution[second])
        XCTAssertEqual(game.penalty, 20)
        XCTAssertFalse(game.canUndo)
        game.enter(Self.solution[first], in: first)
        game.undo()
        XCTAssertEqual(game.digits[first], 0)
    }

    func testNotes() throws {
        var game = try newGame()
        let cell = Self.empty[0]
        let digit = Self.solution[cell]
        let peer = try XCTUnwrap(SudokuMini.peers[cell].first { Self.puzzle[$0] == 0 })
        for note in [digit, wrongDigit(cell)] { game.note(note, in: peer) }
        game.note(1, in: cell)
        game.note(2, in: cell)
        game.note(1, in: cell)
        XCTAssertEqual(game.notes[cell], [2])
        game.enter(digit, in: cell)
        XCTAssertEqual(game.notes[peer], [wrongDigit(cell)], "The digit can't go there any more")
        game.undo()
        XCTAssertEqual(game.notes[peer], [digit, wrongDigit(cell)])
        game.enter(wrongDigit(cell), in: cell)
        XCTAssertEqual(game.notes[peer].count, 2, "Only a right digit leaves the notes")
        game.erase(cell)
        XCTAssertEqual(game.notes[cell], [2], "Under the digit")
        game.erase(cell)
        XCTAssertFalse(game.canErase(cell))
        XCTAssertEqual(game.mistakes, 1)
    }

    func testResultWordsMatchTheServer() throws {
        let texts = try example("resultTexts")
        for (key, names, seconds) in [
            ("one", ["Ann"], 115), ("two", ["Ann", "Ben"], 115), ("three", ["Ann", "Ben", "Cat"], 7209),
        ] {
            XCTAssertEqual(SudokuText.winner(names: names, seconds: seconds), texts[key] as? String, key)
        }
    }

    private func results(_ seconds: [String: Int]) -> SudokuResults {
        SudokuResults(
            puzzle: Self.puzzle, solution: Self.solution, seconds: seconds, mistakes: ["ann": 1], hints: ["ann": 1, "cat": 2]
        )
    }

    func testScoresAreFastestFirst() {
        let scores = SudokuText.scores(
            playedIds: ["ann", "ben", "cat"], results: results(["ann": 115, "ben": 65, "cat": 65])
        ) { names[$0] }
        XCTAssertEqual(scores.map(\.id), ["ben", "cat", "ann"])
        XCTAssertEqual(scores.map(\.text), ["1:05", "1:05", "1:55"])
        XCTAssertEqual(scores.map(\.detail), ["No mistakes", "No mistakes, 2 hints", "1 mistake, 1 hint"])
        XCTAssertEqual(scores.map(\.isWinner), [true, true, false])
        XCTAssertEqual(scores[2].spoken, "1 minute 55 seconds, 1 mistake, 1 hint")
        XCTAssertEqual(SudokuText.winnerText(scores), "Ben and Cat tied at Mini Sudoku in 1:05")
        XCTAssertNil(SudokuText.winnerText([]))
    }

    func testCellsForVoiceOver() throws {
        var game = try newGame()
        let cell = Self.empty[0]
        XCTAssertEqual(SudokuText.place(8), "Row 2, column 3")
        XCTAssertEqual(SudokuText.content(game, 0), "4")
        XCTAssertEqual(SudokuText.content(game, cell), "Empty")
        game.note(3, in: cell)
        game.note(1, in: cell)
        XCTAssertEqual(SudokuText.content(game, cell), "Empty, notes 1 3")
        game.enter(wrongDigit(cell), in: cell)
        XCTAssertEqual(SudokuText.content(game, cell), "\(wrongDigit(cell)), wrong")
    }

    // MARK: The card

    func testCard() {
        func state(_ game: TriviaGame, _ results: SudokuResults? = nil) -> GameCardState {
            let followed = FollowedGame(game: game, results: results.map(GameResults.sudokuMini))
            return GameCardState(followed, mode: .sudokuMini, uid: "ann") { self.names[$0] }
        }
        XCTAssertEqual(state(TriviaGame()), GameCardState(status: "Nobody has finished yet", action: "Play"))
        XCTAssertEqual(state(TriviaGame(playerIds: ["ann"])).action, "Continue")
        XCTAssertEqual(
            state(TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"]), results(["ann": 60])),
            GameCardState(status: "1 person has finished. Waiting for the others.", action: "See Results"),
            "No times before the end"
        )
        let finished = TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben", "ann"])
        let won = state(finished, results(["ben": 140, "ann": 115]))
        XCTAssertEqual(won.status, "Ann won Mini Sudoku in 1:55")
        XCTAssertEqual(won.scores.map(\.name), ["Ann", "Ben"])
        XCTAssertEqual(state(finished).status, "This game has ended")
        XCTAssertEqual(state(TriviaGame(isFinished: true)).status, "Nobody played this game")
    }

    // MARK: Playing

    @MainActor
    private func open(_ server: FakeSudokuServer, gameId: String = "game1", today: TodaysGame? = nil) -> SudokuPlay {
        SudokuPlay(
            chatId: "chat1", gameId: gameId, server: server,
            saved: SudokuStore(defaults: defaults, uid: "ann", gameId: gameId), today: today,
            lastLook: .milliseconds(50)
        )
    }

    @MainActor
    private func content(_ play: SudokuPlay, _ followed: FollowedGame? = FollowedGame(game: TriviaGame())) -> SudokuContent {
        SudokuContent(session: play.session, followed: followed, uid: "ann", name: { self.names[$0] })
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    @MainActor
    private func start(_ server: FakeSudokuServer) async -> SudokuPlay {
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .playing }
        return play
    }

    @MainActor
    private func fill(_ cells: some Sequence<Int>, _ play: SudokuPlay) {
        for cell in cells {
            play.select(cell)
            play.enter(Self.solution[cell])
        }
    }

    @MainActor
    func testPlaysFromTheFirstDigitToTheResult() async throws {
        let server = FakeSudokuServer()
        server.seconds = 30
        let play = open(server)
        XCTAssertEqual(content(play), .ready(.init(played: "Nobody has finished yet", canPlay: true)))
        play.play()
        play.play()
        await waitUntil { play.session.phase == .playing }
        XCTAssertEqual(server.joins, 1)
        play.enter(1)
        XCTAssertEqual(play.session.game, try newGame(), "Nothing is selected")

        let cell = Self.empty[0]
        play.select(cell)
        play.enter(wrongDigit(cell))
        XCTAssertEqual(play.session.message, "\(wrongDigit(cell)) is wrong: +10 seconds")
        guard case .playing(let board) = content(play) else { return XCTFail("Not a board") }
        XCTAssertEqual(board.seconds(at: board.startedAt.addingTimeInterval(45)), 55)
        XCTAssertEqual(board.startedAt.timeIntervalSinceNow, -30, accuracy: 5)
        XCTAssertTrue(board.canEnter && board.canErase && board.canUndo)
        play.hint()
        XCTAssertEqual(play.session.message, "Hint: +10 seconds")
        play.select(Self.empty[1])
        XCTAssertNil(play.session.message)
        play.toggleNotes()
        play.enter(2)
        XCTAssertEqual(play.session.game?.notes[Self.empty[1]], [2])
        play.toggleNotes()

        fill(Self.empty.dropFirst(), play)
        XCTAssertEqual(play.session.phase, .sending)
        guard case .playing(let full) = content(play) else { return XCTFail("The full board shows first") }
        XCTAssertTrue(full.isSolved)
        XCTAssertFalse(full.canEnter || full.canErase || full.canUndo)
        await waitUntil { play.session.phase == .results }
        XCTAssertEqual(server.sent, [.init(board: Self.solution, mistakes: 1, hints: 1)])

        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertEqual(results.own, "You solved it in 1:55")
        XCTAssertEqual(results.ownDetail, "1 mistake, 1 hint")
        XCTAssertEqual(results.status, "1 person has finished. The winner shows here when the game ends.")
        XCTAssertEqual(results.scores.map(\.isWinner), [false], "Others can still play")
        XCTAssertEqual(results.solution.digits, Self.solution)
    }

    @MainActor
    func testGoesOnWhereItWasLeft() async throws {
        let server = FakeSudokuServer()
        let first = await start(server)
        first.select(Self.empty[0])
        first.enter(wrongDigit(Self.empty[0]))
        first.select(Self.empty[1])
        first.hint()
        first.select(Self.empty[2])
        first.toggleNotes()
        first.enter(3)

        let second = await start(server)
        let game = try XCTUnwrap(second.session.game)
        XCTAssertEqual(game.digits, first.session.game?.digits)
        XCTAssertEqual(game.notes, first.session.game?.notes)
        XCTAssertEqual(game.penalty, 20)

        let other = open(server, gameId: "game2")
        other.play()
        await waitUntil { other.session.phase == .playing }
        XCTAssertEqual(other.session.game, try newGame(), "Every game has its own board")
    }

    @MainActor
    func testAFullBoardThatWasNotSentIsSentAgain() async throws {
        let server = FakeSudokuServer()
        server.failures = [.offline, .offline]
        let play = await start(server)
        fill(Self.empty, play)
        await waitUntil { play.session.problem != nil }
        XCTAssertEqual(content(play), .sendFailed(GameFailure.offline.message))
        play.retry()
        XCTAssertNil(play.session.problem)
        await waitUntil { play.session.problem != nil }

        // Also after closing the game.
        let again = open(server)
        again.play()
        await waitUntil { again.session.phase == .results }
        XCTAssertEqual(server.sent.count, 3)
        XCTAssertEqual(
            SudokuStore(defaults: defaults, uid: "ann", gameId: "game1").load(try newGame()), try newGame(),
            "Nothing is left on the phone"
        )
    }

    func testOldBoardsGoAway() throws {
        var game = try newGame()
        game.hint(Self.empty[0])
        let now = Date()
        let old = SudokuStore(defaults: defaults, uid: "ann", gameId: "old")
        old.save(game, now: now.addingTimeInterval(-4 * 24 * 60 * 60))
        SudokuStore(defaults: defaults, uid: "ann", gameId: "new").save(game, now: now)
        XCTAssertEqual(old.load(try newGame()), try newGame())
        XCTAssertEqual(SudokuStore(defaults: defaults, uid: "ann", gameId: "new").load(try newGame()).digits, game.digits)
        XCTAssertEqual(SudokuStore(defaults: defaults, uid: "ben", gameId: "new").load(try newGame()), try newGame())
    }

    @MainActor
    func testEndedBeforeItWasDone() async throws {
        let server = FakeSudokuServer()
        server.failures = [.refused(.ended)]
        let play = await start(server)
        fill(Self.empty, play)
        await waitUntil { play.session.phase == .results }
        XCTAssertEqual(content(play), .loading, "Until the results can be read")
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben"]),
            results: .sudokuMini(results(["ben": 60]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "This game ended before you were done, so you're not in the scores.")
        XCTAssertNil(results.own)
        XCTAssertEqual(results.status, "Ben won Mini Sudoku in 1:00")
    }

    @MainActor
    func testReopenedGameSaysWhatIsToday() async throws {
        let server = FakeSudokuServer()
        let play = open(server, today: .started)
        let going = FollowedGame(game: TriviaGame(playerIds: ["ann"]))
        guard case .ready(let ready) = content(play, going) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.action, "Continue")
        XCTAssertEqual(ready.notice, "Today's Mini Sudoku is already in this chat.")
        play.play()
        XCTAssertEqual(content(play, going), .loading)

        let played = FollowedGame(
            game: TriviaGame(playerIds: ["ann"], playedIds: ["ann"]), results: .sudokuMini(results(["ann": 115]))
        )
        guard case .results(let results) = content(open(server, today: .played), played) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "Today's Mini Sudoku is already played — come back tomorrow.")
        XCTAssertEqual(results.own, "You solved it in 1:55")
    }

    @MainActor
    func testDeletionAndLosingThePlace() async throws {
        let server = FakeSudokuServer()
        server.failures = [.refused(.notJoined), .refused(.deleted)]
        let play = await start(server)
        fill(Self.empty, play)
        await waitUntil { play.session.phase == .ready }
        guard case .ready(let ready) = content(play) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.errorText, GameFailure.refused(.notJoined).message)
        play.play()
        await waitUntil { play.session.isDeleted }
        XCTAssertEqual(server.sent.count, 2, "The full board is sent again right after joining")
        XCTAssertEqual(content(play), .message("This game was deleted."))
    }
}

private final class FakeSudokuServer: SudokuPlaying, @unchecked Sendable {
    struct Sent: Equatable {
        var board: [Int]
        var mistakes: Int
        var hints: Int
    }

    /// For the next boards that are sent.
    var failures: [GameFailure] = []
    var seconds = 0
    private(set) var joins = 0
    private(set) var sent: [Sent] = []

    @MainActor
    func joinSudoku(chatId: String, gameId: String) async throws -> SudokuEntry {
        joins += 1
        return .puzzle(SudokuMiniTests.puzzle, seconds: seconds)
    }

    @MainActor
    func submitSudoku(chatId: String, gameId: String, board: [Int], mistakes: Int, hints: Int) async throws -> SudokuResult {
        sent.append(Sent(board: board, mistakes: mistakes, hints: hints))
        if !failures.isEmpty { throw failures.removeFirst() }
        return SudokuResult(
            results: SudokuResults(
                puzzle: SudokuMiniTests.puzzle, solution: SudokuMiniTests.solution, seconds: ["ann": 115],
                mistakes: ["ann": mistakes], hints: ["ann": hints]
            ),
            finished: false
        )
    }
}
