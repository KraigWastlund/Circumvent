import SwiftUI
import XCTest
@testable import Circumvent

final class LinksTests: XCTestCase {
    /// The examples the functions are tested against too.
    private static func contract() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(all["links"] as? [String: Any])
    }

    fileprivate static func example(_ path: [String]) throws -> [String: Any] {
        try path.reduce(try contract()) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
    }

    private func example(_ path: String...) throws -> [String: Any] { try Self.example(path) }

    fileprivate static func entry(_ path: String...) throws -> LinksEntry {
        try JSONDecoder().decode(LinksEntry.self, from: JSONSerialization.data(withJSONObject: example(path)))
    }

    private func encoded(_ value: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]
    private static let solved = ["0000", "1111", "2222", "3333"]
    private static let missed = ["0123", "0123", "0112", "0122"]
    fileprivate static let oneAway = ["Mars", "Twix", "Snickers", "KitKat"]
    fileprivate static let candy = ["Snickers", "Twix", "Milky Way", "KitKat"]

    private static func results(_ patterns: [String: [String]], _ seconds: [String: Int] = [:]) throws -> LinksResults {
        var results = try XCTUnwrap(LinksResults(data: example(["results"])))
        results.patterns = patterns
        results.seconds = seconds
        return results
    }

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .links)),
            try example("startGame", "request") as NSDictionary
        )
        XCTAssertEqual(
            try encoded(GameRepository.LinksRequest(chatId: "chat1", gameId: "game1", words: Self.oneAway, turn: 0)),
            try example("guessLinks", "request") as NSDictionary
        )
    }

    func testDecodesReplies() throws {
        guard case .board(let new) = try Self.entry("joinGame", "replyBeforeGuessing") else { return XCTFail("Not a board") }
        XCTAssertEqual(new.words.count, 16)
        XCTAssertEqual(new, LinksBoard(words: new.words))
        guard case .board(let board) = try Self.entry("joinGame", "replyWhileGuessing") else { return XCTFail("Not a board") }
        XCTAssertEqual(board.guesses.map(\.mark), [.oneAway, .correct])
        XCTAssertEqual(board.found, [LinksGroup(level: .green, name: "Candy bars", words: Self.candy)])
        XCTAssertEqual(board.seconds, 75)
        guard case .result(let result) = try Self.entry("joinGame", "replyAfterPlaying") else { return XCTFail("Not a result") }
        XCTAssertEqual(result.results, LinksResults(data: try example("results")))
        XCTAssertEqual(result.results.groups.map(\.level), LinksLevel.allCases)
        XCTAssertEqual(result.guesses.count, 5)
        XCTAssertTrue(result.finished)
        guard case .board = try Self.entry("guessLinks", "reply") else { return XCTFail("Not a board") }
        guard case .result(let last) = try Self.entry("guessLinks", "lastReply") else { return XCTFail("Not a result") }
        XCTAssertFalse(last.finished)
    }

    func testDecodesDocuments() throws {
        XCTAssertEqual(
            TriviaGame(data: try example("openGame")), TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"])
        )
        XCTAssertEqual(TriviaGame(data: try example("finishedGame"))?.isFinished, true)
        XCTAssertEqual(GameResults(data: try example("newResults"))?.links?.patterns, [:])
        let results = try XCTUnwrap(GameResults(data: try example("results"))?.links)
        XCTAssertEqual(results.groups.map(\.name), ["Planets", "Candy bars", "Ways to laugh", "___ ring"])
        XCTAssertEqual(results.seconds, ["ann": 125, "ben": 240])
        var broken = try example("results")
        broken["seconds"] = nil
        XCTAssertNil(GameResults(data: broken))
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .links(gameId: "game1"))
        XCTAssertEqual(message.gameId, "game1")
        XCTAssertEqual(MessageHelpers.previewText(for: message), try Self.contract()["chatPreview"] as? String)
        XCTAssertNil(MessageHelpers.copyableText(for: message))
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
    }

    // MARK: Rules and wording

    func testWinnersMatchTheServer() throws {
        let examples = try XCTUnwrap(try Self.contract()["winners"] as? [[String: Any]])
        XCTAssertFalse(examples.isEmpty)
        for example in examples {
            let results = try Self.results(
                XCTUnwrap(example["patterns"] as? [String: [String]]), XCTUnwrap(example["seconds"] as? [String: Int])
            )
            XCTAssertEqual(
                Links.winners(playedIds: ["ann", "ben"], results: results), example["winners"] as? [String],
                example["about"] as? String ?? ""
            )
        }
    }

    func testScoresAreBestFirst() throws {
        let results = try Self.results(
            ["ann": Self.missed, "ben": Self.solved, "cat": ["0001"] + Self.solved, "dan": Self.solved],
            ["ann": 5, "ben": 3725, "cat": 61, "dan": 60]
        )
        let scores = LinksText.scores(playedIds: ["ann", "ben", "cat", "dan"], results: results) { $0 }
        XCTAssertEqual(scores.map(\.id), ["dan", "ben", "cat", "ann"])
        XCTAssertEqual(scores.map(\.text), ["4/4", "4/4", "4/4", "0/4"])
        XCTAssertEqual(
            scores.map(\.detail), ["No mistakes, 1:00", "No mistakes, 1:02:05", "1 mistake, 1:01", "4 mistakes, 0:05"]
        )
        XCTAssertEqual(scores[2].spoken, "4 of 4 groups with 1 mistake in 1 minute 1 second")
        XCTAssertEqual(scores.map(\.isWinner), [true, false, false, false])
    }

    func testResultWordsMatchTheServer() throws {
        let texts = try example("resultTexts")
        for (key, names, found) in [
            ("one", ["Ann"], 4), ("two", ["Ann", "Ben"], 4), ("three", ["Ann", "Ben", "Cat"], 2), ("nobody", [], 0),
        ] {
            XCTAssertEqual(LinksText.winner(names: names, found: found), texts[key] as? String, key)
        }
    }

    func testSharedSquaresDontSayTheWords() {
        XCTAssertEqual(LinksText.shared(["0111", "1111"]), "Four of a Kind 1/4\n\n🟨🟩🟩🟩\n🟩🟩🟩🟩")
    }

    // MARK: The card

    func testCard() throws {
        func state(_ game: TriviaGame, _ results: LinksResults? = nil) -> GameCardState {
            let followed = FollowedGame(game: game, results: results.map(GameResults.links))
            return GameCardState(followed, mode: .links, uid: "ann") { self.names[$0] }
        }
        XCTAssertEqual(state(TriviaGame()), GameCardState(status: "Nobody has finished yet", action: "Play"))
        XCTAssertEqual(state(TriviaGame(playerIds: ["ann"])).action, "Continue")
        let some = try Self.results(["ann": Self.solved], ["ann": 60])
        XCTAssertEqual(
            state(TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"]), some),
            GameCardState(status: "1 person has finished. Waiting for the others.", action: "See Results"),
            "No scores before the end"
        )
        let finished = TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben", "ann"])
        let won = state(finished, try Self.results(["ben": Self.missed, "ann": Self.solved], ["ben": 9, "ann": 60]))
        XCTAssertEqual(won.status, "Ann won Four of a Kind with all 4 groups")
        XCTAssertEqual(won.scores.map(\.name), ["Ann", "Ben"])
        XCTAssertEqual(won.scores.map(\.linksPattern), [Self.solved, Self.missed])
        XCTAssertEqual(
            state(finished, try Self.results(["ben": Self.missed, "ann": Self.missed])).status, "Nobody found a group in Four of a Kind"
        )
        XCTAssertEqual(state(finished).status, "This game has ended")
        XCTAssertEqual(state(TriviaGame(isFinished: true)).status, "Nobody played this game")
    }

    // MARK: Playing

    @MainActor
    private func open(_ server: FakeLinksServer, today: TodaysGame? = nil) -> LinksPlay {
        LinksPlay(chatId: "chat1", gameId: "game1", server: server, today: today, revealTime: .milliseconds(50))
    }

    @MainActor
    private func content(_ play: LinksPlay, _ followed: FollowedGame? = FollowedGame(game: TriviaGame())) -> LinksContent {
        LinksContent(session: play.session, followed: followed, uid: "ann", name: { self.names[$0] })
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    @MainActor
    private func start(_ server: FakeLinksServer) async -> LinksPlay {
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .playing }
        return play
    }

    @MainActor
    private func attempt(_ words: [String], _ play: LinksPlay) async {
        words.forEach(play.toggle)
        play.submit()
        await waitUntil { !play.session.isSending }
    }

    @MainActor
    func testPlaysFromTheFirstTryToTheResult() async throws {
        let server = try FakeLinksServer()
        let play = open(server)
        XCTAssertEqual(content(play), .ready(.init(played: "Nobody has finished yet", canPlay: true)))
        play.play()
        play.play()
        await waitUntil { play.session.phase == .playing }
        XCTAssertEqual(server.joins, 1)

        await attempt(Self.oneAway, play)
        XCTAssertEqual(play.session.message, "One away!")
        XCTAssertEqual(play.session.mistakesLeft, 3)
        XCTAssertEqual(play.session.misses, 1)
        XCTAssertEqual(play.session.selected, Self.oneAway, "To change just one of them")

        play.toggle("Mars")
        XCTAssertNil(play.session.message)
        await attempt(["Milky Way"], play)
        XCTAssertEqual(play.session.found.map(\.level), [.green])
        XCTAssertEqual(play.session.words.count, 12)
        XCTAssertTrue(play.session.selected.isEmpty)
        XCTAssertEqual(play.session.misses, 1)

        server.isLast = true
        await attempt(["Ear", "Key", "Nose", "Onion"], play)
        XCTAssertEqual(server.tries.map(\.turn), [0, 1, 2])
        guard case .playing(let board) = content(play) else { return XCTFail("All groups show on the board first") }
        XCTAssertEqual(board.found.map(\.level), [.green, .yellow, .blue, .purple])
        XCTAssertEqual(board.message, "You found them all!")
        XCTAssertEqual(board.finalSeconds, 125)
        XCTAssertTrue(board.words.isEmpty)
        await waitUntil { play.session.phase == .results }

        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertEqual(results.own, "You found all 4 groups")
        XCTAssertEqual(results.ownDetail, "1 mistake, 2:05")
        XCTAssertEqual(results.status, "1 person has finished. The winner shows here when the game ends.")
        XCTAssertEqual(results.scores.map(\.isWinner), [false], "Others can still play")
        XCTAssertEqual(results.shared, "Four of a Kind 4/4\n\n🟨🟩🟩🟩\n🟩🟩🟩🟩\n🟨🟨🟨🟨\n🟦🟦🟦🟦\n🟪🟪🟪🟪")
    }

    @MainActor
    func testSelectsUpToFourWords() async throws {
        let server = try FakeLinksServer()
        let play = open(server)
        play.toggle("Mars")
        XCTAssertTrue(play.session.selected.isEmpty, "Not before Play")
        play.play()
        await waitUntil { play.session.phase == .playing }
        ["Mars", "Twix", "Ear", "Pluto"].forEach(play.toggle)
        XCTAssertFalse(play.session.canSubmit)
        play.submit()
        XCTAssertFalse(play.session.isSending)
        ["Key", "Venus"].forEach(play.toggle)
        XCTAssertEqual(play.session.selected, ["Mars", "Twix", "Ear", "Key"])
        play.toggle("Twix")
        XCTAssertEqual(play.session.selected, ["Mars", "Ear", "Key"])
        play.deselectAll()
        XCTAssertTrue(play.session.selected.isEmpty)
        XCTAssertTrue(server.tries.isEmpty)
    }

    @MainActor
    func testTheSameFourAgainAreNotSent() async throws {
        let server = try FakeLinksServer()
        let play = await start(server)
        await attempt(Self.oneAway, play)
        play.deselectAll()
        await attempt(Self.oneAway.reversed(), play)
        XCTAssertEqual(play.session.message, "You already tried those four.")
        XCTAssertEqual(play.session.mistakesLeft, 3)
        XCTAssertEqual(server.tries.count, 1)
    }

    @MainActor
    func testShuffledOrderStaysAfterATry() async throws {
        let play = await start(try FakeLinksServer())
        let before = play.session.words
        play.shuffle()
        let shuffled = play.session.words
        XCTAssertEqual(Set(shuffled), Set(before))
        await attempt(Self.oneAway, play)
        XCTAssertEqual(play.session.words, shuffled)
        play.deselectAll()
        await attempt(Self.candy, play)
        XCTAssertEqual(play.session.words, shuffled.filter { !Self.candy.contains($0) })
    }

    @MainActor
    func testAnUnsentTryStaysToSendAgain() async throws {
        let server = try FakeLinksServer()
        server.failures = [.offline]
        let play = await start(server)
        await attempt(Self.oneAway, play)
        XCTAssertEqual(play.session.message, GameFailure.offline.message)
        XCTAssertEqual(play.session.selected, Self.oneAway)
        XCTAssertEqual(play.session.mistakesLeft, 4)
        await attempt([], play)
        XCTAssertEqual(server.tries.map(\.turn), [0, 0])
        XCTAssertEqual(play.session.message, "One away!")
    }

    func testATryThatWasNotCountedIsNoMistake() throws {
        guard case .board(let first) = try Self.entry("joinGame", "replyBeforeGuessing") else { return XCTFail("Not a board") }
        var session = LinksSession()
        session.entered(.board(first), now: Date())
        ["Ear", "Key", "Nose", "Mars"].forEach { session.toggle($0) }
        XCTAssertNotNil(session.submit())
        // Another device was faster.
        session.judged(try Self.entry("joinGame", "replyWhileGuessing"), now: Date())
        XCTAssertNil(session.message)
        XCTAssertEqual(session.misses, 0)
        XCTAssertEqual(session.mistakesLeft, 3)
        XCTAssertEqual(session.selected, ["Ear", "Key", "Nose", "Mars"])
    }

    func testTheTimeGoesOnFromWhatTheServerSays() throws {
        guard case .board(var board) = try Self.entry("joinGame", "replyWhileGuessing") else { return XCTFail("Not a board") }
        let now = Date(timeIntervalSince1970: 10_000)
        var session = LinksSession()
        session.entered(.board(board), now: now)
        XCTAssertEqual(session.startedAt, now.addingTimeInterval(-75))
        ["Ear", "Key", "Nose", "Mars"].forEach { session.toggle($0) }
        _ = session.submit()
        board.seconds = 80
        session.judged(.board(board), now: now.addingTimeInterval(5.9))
        XCTAssertEqual(session.startedAt, now.addingTimeInterval(-75), "No jump for a part of a second")
    }

    @MainActor
    func testEndedWhilePlaying() async throws {
        let server = try FakeLinksServer()
        server.failures = [.refused(.ended)]
        let play = await start(server)
        await attempt(Self.oneAway, play)
        XCTAssertEqual(content(play), .loading, "Until the results can be read")
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben"]),
            results: .links(try Self.results(["ben": Self.solved], ["ben": 60]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "This game ended before you finished.")
        XCTAssertNil(results.own)
        XCTAssertNil(results.shared)
        XCTAssertEqual(results.status, "Ben won Four of a Kind with all 4 groups")
        XCTAssertEqual(results.groups.count, 4)
    }

    @MainActor
    func testReopenedGameNeedsNoPlayAndSaysWhatIsToday() async throws {
        let server = try FakeLinksServer()
        let play = open(server, today: .started)
        let going = FollowedGame(game: TriviaGame(playerIds: ["ann"]))
        guard case .ready(let ready) = content(play, going) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.action, "Continue")
        XCTAssertEqual(ready.notice, "Today's Four of a Kind is already in this chat.")
        play.play()
        XCTAssertEqual(content(play, going), .loading)
        await waitUntil { play.session.phase == .playing }

        let played = FollowedGame(
            game: TriviaGame(playerIds: ["ann"], playedIds: ["ann"]),
            results: .links(try Self.results(["ann": ["0000"] + Self.missed], ["ann": 30]))
        )
        guard case .results(let results) = content(open(server, today: .played), played) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "Today's Four of a Kind is already played — come back tomorrow.")
        XCTAssertEqual(results.own, "You found 1 of 4 groups")
    }

    @MainActor
    func testDeletionAndLosingThePlace() async throws {
        let server = try FakeLinksServer()
        server.failures = [.refused(.notJoined), .refused(.deleted)]
        let play = await start(server)
        await attempt(Self.oneAway, play)
        guard case .ready(let ready) = content(play) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.errorText, GameFailure.refused(.notJoined).message)
        play.play()
        await waitUntil { play.session.phase == .playing }
        XCTAssertEqual(play.session.selected, Self.oneAway)
        await attempt([], play)
        XCTAssertEqual(content(play), .message("This game was deleted."))
    }
}

/// Judges like the server, for the puzzle in the contract.
final class FakeLinksServer: LinksPlaying, @unchecked Sendable {
    var failures: [GameFailure] = []
    /// The next try ends the game.
    var isLast = false
    private(set) var joins = 0
    private(set) var tries: [(words: [String], turn: Int)] = []
    private var board: LinksBoard
    private let lastReply: LinksEntry
    private let green: LinksGroup

    init() throws {
        guard case .board(let board) = try LinksTests.entry("joinGame", "replyBeforeGuessing"),
              case .result(let result) = try LinksTests.entry("guessLinks", "lastReply") else {
            throw GameFailure.unknown
        }
        self.board = board
        lastReply = .result(result)
        green = result.results.groups[1]
    }

    @MainActor
    func joinLinks(chatId: String, gameId: String) async throws -> LinksEntry {
        joins += 1
        return .board(board)
    }

    @MainActor
    func guessLinks(chatId: String, gameId: String, words: [String], turn: Int) async throws -> LinksEntry {
        tries.append((words, turn))
        if !failures.isEmpty { throw failures.removeFirst() }
        if isLast { return lastReply }
        let isGreen = Set(words) == Set(green.words)
        board.guesses.append(LinksGuess(words: words, mark: isGreen ? .correct : .oneAway))
        if isGreen { board.found.append(green) }
        return .board(board)
    }
}
