import SwiftUI
import XCTest
@testable import Circumvent

final class WordGuessTests: XCTestCase {
    /// The examples the functions are tested against too.
    private static func contract() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(all["wordGuess"] as? [String: Any])
    }

    private func example(_ path: String...) throws -> [String: Any] {
        try path.reduce(try Self.contract()) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
    }

    private func entry(_ path: String...) throws -> WordGuessEntry {
        let json = try path.reduce(try Self.contract()) { try XCTUnwrap($0[$1] as? [String: Any], $1) }
        return try JSONDecoder().decode(WordGuessEntry.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func encoded(_ value: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
    }

    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]
    private static let solved = "ccccc"
    private static let miss = "aapac"

    // MARK: What the app and the server exchange

    func testRequestsAreWhatTheFunctionsExpect() throws {
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .wordGuess)),
            try example("startGame", "request") as NSDictionary
        )
        XCTAssertEqual(
            try encoded(GameRepository.StartRequest(chatId: "chat1", mode: .trivia(.hard))),
            ["chatId": "chat1", "kind": "trivia", "level": "hard"]
        )
        XCTAssertEqual(
            try encoded(GameRepository.GuessRequest(chatId: "chat1", gameId: "game1", guess: "paper", turn: 0)),
            try example("guessWord", "request") as NSDictionary
        )
    }

    func testDecodesWhetherTheChatHadItsGameToday() throws {
        func reply(_ name: String) throws -> GameRepository.StartReply {
            try JSONDecoder().decode(
                GameRepository.StartReply.self, from: JSONSerialization.data(withJSONObject: example("startGame", name))
            )
        }
        XCTAssertNil(try reply("reply").today)
        XCTAssertEqual(try reply("replyWhenStarted").today, .started)
        XCTAssertEqual(try reply("replyWhenPlayed").today, .played)
        XCTAssertEqual(try reply("replyWhenPlayed").gameId, "game1")
        let later = try JSONDecoder().decode(
            GameRepository.StartReply.self, from: Data(#"{"gameId": "game1", "already": "new"}"#.utf8)
        )
        XCTAssertNil(later.today, "A word this version doesn't know still opens the game")
    }

    func testDecodesReplies() throws {
        XCTAssertEqual(try entry("joinGame", "replyBeforeGuessing"), .board(WordBoard()))
        XCTAssertEqual(try entry("joinGame", "replyWhileGuessing"), .board(WordBoard(guesses: ["paper"], marks: ["ppcpa"])))
        XCTAssertEqual(try entry("guessWord", "reply"), try entry("joinGame", "replyWhileGuessing"))
        guard case .result(let result) = try entry("joinGame", "replyAfterPlaying") else { return XCTFail("Not a result") }
        XCTAssertEqual(result.word, "apple")
        XCTAssertEqual(result.board, WordBoard(guesses: ["paper", "apple"], marks: ["ppcpa", Self.solved]))
        XCTAssertEqual(result.patterns["ben"]?.count, 6)
        XCTAssertTrue(result.finished)
        guard case .result = try entry("guessWord", "lastReply") else { return XCTFail("Not a result") }
    }

    func testDecodesDocuments() throws {
        XCTAssertEqual(
            TriviaGame(data: try example("openGame")), TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"])
        )
        XCTAssertEqual(TriviaGame(data: try example("finishedGame"))?.isFinished, true)
        XCTAssertEqual(GameResults(data: try example("newResults")), .wordGuess(.init(word: "apple", patterns: [:])))
        XCTAssertEqual(GameResults(data: try example("results"))?.wordGuess?.patterns["ann"], ["ppcpa", Self.solved])
        XCTAssertNil(GameResults(data: ["word": "apple"]))
    }

    func testCardIsReadFromTheMessage() throws {
        var data = try example("card")
        data["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "game1", chatId: "chat1", data: data))
        XCTAssertEqual(message.game, .wordGuess(gameId: "game1"))
        XCTAssertEqual(message.gameId, "game1")
        XCTAssertEqual(MessageHelpers.previewText(for: message), "Word Guess")
        XCTAssertNil(MessageHelpers.copyableText(for: message))
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        XCTAssertTrue(MessageDeletion.canDelete(message, currentUid: "ann"))
        XCTAssertEqual(MessageReply.quote(of: message, senderName: "Ann", senderColorHex: nil).symbol, GameMode.wordGuess.symbol)
    }

    // MARK: Rules and wording

    func testKeysShowTheBestOfEveryGuess() {
        // P and E are first in another spot, then correct, then in another spot again.
        let board = WordBoard(guesses: ["paper", "apple", "paper"], marks: ["ppcpa", Self.solved, "ppcpa"])
        XCTAssertEqual(board.keys, ["p": .correct, "a": .correct, "e": .correct, "r": .absent, "l": .correct])
        // The second E is gray because the word has only one.
        XCTAssertEqual(WordBoard(guesses: ["eerie"], marks: ["paaaa"]).keys["e"], .present)
    }

    /// The same as in `firebase/functions/test/wordGuess.test.ts`.
    func testWinnersMatchTheServer() {
        func solvedIn(_ count: Int) -> [String] { Array(repeating: "aaaaa", count: count - 1) + [Self.solved] }
        let patterns = [
            "ann": solvedIn(4), "ben": solvedIn(3), "cat": solvedIn(3), "dan": Array(repeating: "aaaaa", count: 6),
            "eve": solvedIn(6),
        ]
        XCTAssertEqual(WordGuess.winners(playedIds: ["dan", "cat", "ann", "ben"], patterns: patterns), ["cat", "ben"])
        XCTAssertEqual(WordGuess.winners(playedIds: ["dan", "eve"], patterns: patterns), ["eve"])
        XCTAssertEqual(WordGuess.winners(playedIds: ["dan"], patterns: patterns), [])
        XCTAssertEqual(WordGuess.winners(playedIds: [], patterns: [:]), [])

        let scores = WordGuessText.scores(playedIds: ["dan", "eve", "ann", "cat", "ben"], patterns: patterns) { $0 }
        XCTAssertEqual(scores.map(\.id), ["cat", "ben", "ann", "eve", "dan"], "Solved first, then fewest guesses")
        XCTAssertEqual(scores.map(\.text), ["3/6", "3/6", "4/6", "6/6", "X/6"])
        XCTAssertEqual(scores.map(\.isWinner), [true, true, false, false, false])
    }

    func testResultWordsMatchTheServer() throws {
        let texts = try example("resultTexts")
        for (key, names, count) in [
            ("oneGuess", ["Ann"], 1), ("one", ["Ann"], 3), ("two", ["Ann", "Ben"], 3), ("three", ["Ann", "Ben", "Cat"], 3),
            ("nobody", [], 0),
        ] {
            XCTAssertEqual(WordGuessText.winner(names: names, guessCount: count), texts[key] as? String, key)
        }
    }

    func testSharedTilesDontSayTheWord() {
        XCTAssertEqual(WordGuessText.shared(["ppcpa", Self.solved]), "Word Guess 2/6\n🟨🟨🟩🟨⬜\n🟩🟩🟩🟩🟩")
        XCTAssertTrue(WordGuessText.shared(Array(repeating: Self.miss, count: 6)).hasPrefix("Word Guess X/6\n⬜⬜🟨⬜🟩"))
    }

    // MARK: The card

    func testCard() {
        func state(_ game: TriviaGame, _ patterns: [String: [String]]? = nil) -> GameCardState {
            let results = patterns.map { GameResults.wordGuess(WordGuessResults(word: "apple", patterns: $0)) }
            return GameCardState(FollowedGame(game: game, results: results), mode: .wordGuess, uid: "ann") { self.names[$0] }
        }
        XCTAssertEqual(state(TriviaGame()), GameCardState(status: "Nobody has finished yet", action: "Play"))
        XCTAssertEqual(state(TriviaGame(playerIds: ["ann"])).action, "Continue")
        XCTAssertEqual(
            state(TriviaGame(playerIds: ["ann", "ben"], playedIds: ["ann"])),
            GameCardState(status: "1 person has finished. Waiting for the others.", action: "See Results")
        )
        let finished = TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben", "ann"])
        let missed = Array(repeating: Self.miss, count: 6)
        let won = state(finished, ["ben": missed, "ann": [Self.miss, Self.solved]])
        XCTAssertEqual(won.status, "Ann won Word Guess in 2 guesses")
        XCTAssertEqual(won.scores.map(\.name), ["Ann", "Ben"])
        XCTAssertEqual(state(finished, ["ben": missed, "ann": missed]).status, "Nobody found the word in Word Guess")
        XCTAssertEqual(state(finished).status, "This game has ended")
        XCTAssertEqual(state(TriviaGame(isFinished: true), [:]).status, "Nobody played this game")
    }

    // MARK: Playing

    @MainActor
    private func open(_ server: FakeWordServer, today: TodaysWordGuess? = nil) -> WordGuessPlay {
        WordGuessPlay(chatId: "chat1", gameId: "game1", server: server, today: today, revealTime: .milliseconds(50))
    }

    @MainActor
    private func content(_ play: WordGuessPlay, _ followed: FollowedGame? = FollowedGame(game: TriviaGame())) -> WordGuessContent {
        WordGuessContent(session: play.session, followed: followed, uid: "ann", name: { self.names[$0] })
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    @MainActor
    private func enter(_ word: String, _ play: WordGuessPlay) async {
        word.forEach(play.type)
        play.submit()
        await waitUntil { !play.session.isSending }
    }

    @MainActor
    func testPlaysFromTheFirstGuessToTheResult() async {
        let server = FakeWordServer()
        let play = open(server)
        XCTAssertEqual(content(play), .ready(.init(played: "Nobody has finished yet", canPlay: true)))
        play.play()
        play.play()
        await waitUntil { play.session.phase == .guessing }
        XCTAssertEqual(server.joins, 1)

        await enter("Paper", play)
        XCTAssertEqual(server.guesses.map(\.word), ["paper"])
        guard case .guessing(let guessing) = content(play) else { return XCTFail("Not guessing") }
        XCTAssertEqual(guessing, .init(board: WordBoard(guesses: ["paper"], marks: ["ppcpa"])))

        await enter("apple", play)
        XCTAssertEqual(server.guesses.map(\.turn), [0, 1])
        XCTAssertEqual(play.session.phase, .revealing)
        guard case .guessing(let last) = content(play) else { return XCTFail("The last guess turns over first") }
        XCTAssertEqual(last.board.marks.last, Self.solved)
        await waitUntil { play.session.phase == .results }

        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertEqual(results.own, "You got it in 2 guesses")
        XCTAssertEqual(results.word, "apple")
        XCTAssertEqual(results.board?.guesses, ["paper", "apple"])
        XCTAssertEqual(results.status, "1 person has finished. The winner shows here when the game ends.")
        XCTAssertEqual(results.scores.map(\.isWinner), [false], "Others can still play")
        XCTAssertEqual(results.shared, "Word Guess 2/6\n🟨🟨🟩🟨⬜\n🟩🟩🟩🟩🟩")
    }

    @MainActor
    func testSaysThatTodaysGameIsAlreadyThere() async {
        let play = open(FakeWordServer(), today: .started)
        guard case .ready(let ready) = content(play) else { return XCTFail("Not ready") }
        XCTAssertEqual(ready.notice, "Today's Word Guess is already in this chat.")
        XCTAssertTrue(ready.canPlay)
        play.play()
        await waitUntil { play.session.phase == .guessing }
        await enter("paper", play)
        await enter("apple", play)
        await waitUntil { play.session.phase == .results }
        guard case .results(let results) = content(play) else { return XCTFail("Not results") }
        XCTAssertNil(results.notice, "They played it just now")
    }

    @MainActor
    func testSaysToComeBackTomorrowOncePlayed() async {
        let server = FakeWordServer()
        server.entry = .result(FakeWordServer.result)
        let followed = FollowedGame(
            game: TriviaGame(playerIds: ["ann"], playedIds: ["ann"]),
            results: .wordGuess(WordGuessResults(word: "apple", patterns: ["ann": ["ppcpa", Self.solved]]))
        )
        let play = open(server, today: .played)
        let notice = "Today's Word Guess is already played — come back tomorrow."
        guard case .results(let before) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(before.notice, notice)
        play.loadOwnResult()
        await waitUntil { play.session.own != nil }
        guard case .results(let after) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(after.notice, notice)
        guard case .results(let fromCard) = content(open(server), followed) else { return XCTFail("Not results") }
        XCTAssertNil(fromCard.notice, "Only when they asked for a new game")
    }

    @MainActor
    func testTypingStopsAtFiveLettersAndTakesOnlyLetters() async {
        let server = FakeWordServer()
        let play = open(server)
        play.type("a")
        XCTAssertEqual(play.session.typed, "", "Not before Play")
        play.play()
        await waitUntil { play.session.phase == .guessing }
        "ap1é pLesx".forEach(play.type)
        XCTAssertEqual(play.session.typed, "apple")
        play.deleteLetter()
        play.submit()
        XCTAssertEqual(play.session.errorText, "Not enough letters")
        XCTAssertEqual(play.session.refusals, 1)
        XCTAssertTrue(server.guesses.isEmpty)
        play.type("e")
        XCTAssertNil(play.session.errorText)
        play.submit()
        play.submit()
        play.type("x")
        play.deleteLetter()
        XCTAssertEqual(play.session.typed, "apple", "Nothing changes while it is checked")
        await waitUntil { !play.session.isSending }
        XCTAssertEqual(server.guesses.count, 1)
    }

    @MainActor
    func testARefusedOrUnsentGuessStaysToChangeOrTryAgain() async {
        let server = FakeWordServer()
        server.failures = [.refused(.notAWord), .offline]
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .guessing }
        await enter("paper", play)
        XCTAssertEqual(play.session.errorText, "That's not in the word list.")
        XCTAssertEqual(play.session.typed, "paper")
        await enter("", play)
        XCTAssertEqual(play.session.errorText, GameFailure.offline.message)
        await enter("", play)
        XCTAssertEqual(play.session.board.guesses, ["paper"])
        XCTAssertEqual(server.guesses.map(\.turn), [0, 0, 0])
        XCTAssertEqual(play.session.refusals, 2)
    }

    @MainActor
    func testGoesOnWhereItWasLeft() async {
        let server = FakeWordServer()
        server.entry = .board(WordBoard(guesses: ["paper"], marks: ["ppcpa"]))
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .guessing }
        await enter("apple", play)
        XCTAssertEqual(server.guesses.map(\.turn), [1])
    }

    @MainActor
    func testEndedWhileGuessing() async {
        let server = FakeWordServer()
        server.failures = [.refused(.ended)]
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .guessing }
        await enter("paper", play)
        XCTAssertEqual(content(play), .loading, "Until the results can be read")
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ben", "ann"], playedIds: ["ben"]),
            results: .wordGuess(WordGuessResults(word: "apple", patterns: ["ben": [Self.solved]]))
        )
        guard case .results(let results) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(results.notice, "This game ended before you finished.")
        XCTAssertNil(results.own)
        XCTAssertNil(results.shared)
        XCTAssertEqual(results.status, "Ben won Word Guess in 1 guess")
    }

    @MainActor
    func testReopenedGameShowsOwnGuesses() async {
        let server = FakeWordServer()
        server.entry = .result(FakeWordServer.result)
        let play = open(server)
        let followed = FollowedGame(
            game: TriviaGame(isFinished: true, playerIds: ["ann", "ben"], playedIds: ["ann", "ben"]),
            results: .wordGuess(WordGuessResults(word: "apple", patterns: ["ann": ["ppcpa", Self.solved], "ben": [Self.solved]]))
        )
        guard case .results(let before) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(before.own, "You got it in 2 guesses")
        XCTAssertNil(before.board)
        play.loadOwnResult()
        play.loadOwnResult()
        await waitUntil { play.session.own != nil }
        XCTAssertEqual(server.joins, 1)
        guard case .results(let after) = content(play, followed) else { return XCTFail("Not results") }
        XCTAssertEqual(after.board?.guesses, ["paper", "apple"])
        XCTAssertEqual(after.status, "Ben won Word Guess in 1 guess", "The newest players, not those from the reply")
    }

    @MainActor
    func testDeletionReplacesTheGame() async {
        let server = FakeWordServer()
        server.failures = [.refused(.deleted)]
        let play = open(server)
        play.play()
        await waitUntil { play.session.phase == .guessing }
        await enter("paper", play)
        XCTAssertEqual(content(play), .message("This game was deleted."))
    }
}

/// Judges like the server, for the word apple.
final class FakeWordServer: WordGuessPlaying, @unchecked Sendable {
    static let result = WordResult(
        word: "apple", guesses: ["paper", "apple"], marks: ["ppcpa", "ccccc"],
        patterns: ["ann": ["ppcpa", "ccccc"]], finished: false
    )

    var entry = WordGuessEntry.board(WordBoard())
    var failures: [GameFailure] = []
    private(set) var joins = 0
    private(set) var guesses: [(word: String, turn: Int)] = []

    @MainActor
    func joinWordGuess(chatId: String, gameId: String) async throws -> WordGuessEntry {
        joins += 1
        return entry
    }

    @MainActor
    func guess(chatId: String, gameId: String, word: String, turn: Int) async throws -> WordGuessEntry {
        guesses.append((word, turn))
        if !failures.isEmpty { throw failures.removeFirst() }
        return word == "apple" ? .result(Self.result) : .board(WordBoard(guesses: [word], marks: ["ppcpa"]))
    }
}
