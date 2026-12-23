import XCTest
@testable import Circumvent

private func text(
    _ id: String, _ text: String, chat: String = "c1", at seconds: TimeInterval = 1_000, editedAt: TimeInterval? = nil
) -> Message {
    Message(id: id, chatId: chat, senderId: "alice", type: .text, text: text,
            createdAt: Date(timeIntervalSince1970: seconds),
            editedAt: editedAt.map(Date.init(timeIntervalSince1970:)))
}

private func tombstone(_ id: String, at seconds: TimeInterval = 1_000, deletedAt: TimeInterval) -> Message {
    Message(id: id, chatId: "c1", senderId: "alice", type: .text,
            createdAt: Date(timeIntervalSince1970: seconds),
            isDeleted: true, deletedAt: Date(timeIntervalSince1970: deletedAt), deletedBy: "alice")
}

final class MessageSearchLogicTests: XCTestCase {
    private func matches(_ query: String, _ message: String) throws -> Bool {
        let entry = try XCTUnwrap(SearchableMessage(text("m", message)))
        return try XCTUnwrap(MessageSearchQuery(query)).matches(entry)
    }

    func testQuestionFindsItsAnswer() throws {
        XCTAssertTrue(try matches("what was the wifi password?", "The Wi-Fi password is hunter2"))
        XCTAssertTrue(try matches("wi-fi", "wifi is down"))
        XCTAssertFalse(try matches("wifi password", "The wifi is down"))
    }

    func testMatchesWordBeginningsIgnoringCaseAccentsAndApostrophes() throws {
        XCTAssertTrue(try matches("PASS", "my password"))
        XCTAssertFalse(try matches("word", "my password"))
        XCTAssertTrue(try matches("cafe", "Meet at the Café"))
        XCTAssertTrue(try matches("dont", "I don’t know"))
        XCTAssertTrue(try matches("the", "over there"))
    }

    func testEmojiAndTextWithoutSpaces() throws {
        XCTAssertTrue(try matches("🎂", "Happy birthday 🎂!"))
        XCTAssertFalse(try matches("🎂", "Happy birthday"))
        XCTAssertTrue(try matches("東京", "明日東京に行く"))
    }

    func testTooLittleToSearchFor() {
        XCTAssertNil(MessageSearchQuery("  "))
        XCTAssertNil(MessageSearchQuery("w"))
        XCTAssertNotNil(MessageSearchQuery("wi"))
    }

    func testOnlyLiveTextMessagesAreSearchable() {
        XCTAssertNil(SearchableMessage(tombstone("m", deletedAt: 2_000)))
        XCTAssertNil(SearchableMessage(Message(
            id: "s", chatId: "c1", senderId: "system", type: .memberAdded, text: "Kraig added Logan", createdAt: Date()
        )))
        XCTAssertNil(SearchableMessage(Message(
            id: "p", chatId: "c1", senderId: "alice", type: .image, createdAt: Date()
        )))
    }

    func testIndexReplacesEditedAndDropsDeletedMessages() {
        var index = ChatSearchIndex()
        XCTAssertTrue(index.apply([text("a", "one"), text("b", "two")]))
        XCTAssertFalse(index.apply([text("a", "one")]))
        XCTAssertTrue(index.apply([text("a", "three"), tombstone("b", deletedAt: 2_000)]))
        XCTAssertEqual(index.messages.mapValues(\.text), ["a": "three"])
    }

    func testResultsAreNewestFirstAndLimited() throws {
        let query = try XCTUnwrap(MessageSearchQuery("hello"))
        var one = ChatSearchIndex(), two = ChatSearchIndex()
        one.apply([text("a", "hello", at: 1), text("b", "hello", at: 3), text("x", "bye", at: 4)])
        two.apply([text("c", "hello", chat: "c2", at: 2)])
        let chats = ["c1": one.messages, "c2": two.messages]
        let all = MessageSearchLogic.results(for: query, in: chats)
        XCTAssertEqual(all.results.map(\.id), ["c1/b", "c2/c", "c1/a"])
        XCTAssertFalse(all.hasMore)
        let limited = MessageSearchLogic.results(for: query, in: chats, limit: 2)
        XCTAssertEqual(limited.results.count, 2)
        XCTAssertTrue(limited.hasMore)
    }

    func testSnippetShowsTheMatchInALongMessage() throws {
        let query = try XCTUnwrap(MessageSearchQuery("wifi"))
        let long = String(repeating: "blah ", count: 100) + "the\nWi-Fi code " + String(repeating: "more ", count: 100)
        let pieces = MessageSearchLogic.snippet(of: long, query: query)
        XCTAssertEqual(pieces.first?.text, "…")
        XCTAssertEqual(pieces.last?.text, "…")
        XCTAssertEqual(pieces.filter(\.isMatch).map(\.text), ["Wi-Fi"])
        XCTAssertFalse(pieces.contains { $0.text.contains("\n") })
        XCTAssertLessThanOrEqual(pieces.map(\.text.count).reduce(0, +), 202)

        let short = MessageSearchLogic.snippet(of: "wifi is up", query: query)
        XCTAssertEqual(short.map(\.text), ["wifi", " is up"])
    }
}

private final class FakeSource: MessageSearchSource {
    struct Listener {
        var chatId: String
        var change: MessageChange
        var from: Date
        var onChange: (Result<MessageChangeSnapshot, Error>) -> Void
    }

    var server: [String: [Message]] = [:]
    var device: [String: [Message]] = [:]
    var error: Error?
    var pageSize = 2
    /// Whether listeners get the server's answer at once.
    var answers = true
    private(set) var pagesRead = 0
    private(set) var listeners: [Int: Listener] = [:]
    private var nextId = 0

    func searchPage(chatId: String) async throws -> MessageSearchPage {
        try await page(chatId, offset: 0)
    }

    private func page(_ chatId: String, offset: Int) async throws -> MessageSearchPage {
        if let error { throw error }
        pagesRead += 1
        let all = (server[chatId] ?? []).sorted { $0.createdAt > $1.createdAt }
        let end = min(offset + pageSize, all.count)
        var page = MessageSearchPage(messages: Array(all[offset..<end]))
        if end < all.count { page.next = { try await self.page(chatId, offset: end) } }
        return page
    }

    func messagesOnDevice(chatId: String) async -> [Message] { device[chatId] ?? [] }

    func listenToChanges(
        chatId: String,
        change: MessageChange,
        from date: Date,
        onChange: @escaping (Result<MessageChangeSnapshot, Error>) -> Void
    ) -> () -> Void {
        nextId += 1
        let id = nextId
        listeners[id] = Listener(chatId: chatId, change: change, from: date, onChange: onChange)
        if answers { DispatchQueue.main.async { self.answer(id) } }
        return { self.listeners[id] = nil }
    }

    private func answer(_ id: Int) {
        guard let listener = listeners[id] else { return }
        let changed = (server[listener.chatId] ?? []).filter { message in
            listener.change.date(of: message).map { $0 >= listener.from } ?? false
        }
        listener.onChange(.success(MessageChangeSnapshot(messages: changed, isFromCache: false)))
    }

    func answerAll() {
        for id in listeners.keys.sorted() { answer(id) }
    }
}

@MainActor
final class MessageSearchTests: XCTestCase {
    private var source: FakeSource!
    private var store: MessageSearchStore!

    override func setUp() async throws {
        source = FakeSource()
        store = MessageSearchStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("MessageSearchTests-\(UUID().uuidString)", isDirectory: true))
    }

    override func tearDown() async throws {
        store.removeAll()
    }

    private func makeSearch(offlineDelay: Duration = .seconds(30)) -> MessageSearch {
        MessageSearch(source: source, store: store, debounce: .zero, offlineDelay: offlineDelay)
    }

    private func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool
    ) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out: \(what)", file: file, line: line)
    }

    private func ids(_ search: MessageSearch) -> [String] { search.results.map(\.id) }

    /// Searches once, so the chat is saved on the device.
    private func indexOnce() async throws {
        let first = makeSearch()
        first.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("first search") { !first.isWorking }
        try await wait("saved") { store.load(uid: "me", chatId: "c1")?.progress != nil }
        first.reset()
    }

    func testFindsMessagesOnEveryPageAndOnlyInTheUsersChats() async throws {
        source.server["c1"] = (1...5).map { text("m\($0)", "wifi \($0)", at: TimeInterval($0) * 1_000) }
        source.server["other"] = [text("secret", "wifi", chat: "other")]
        let search = makeSearch()
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("results") { !search.isWorking }
        XCTAssertEqual(ids(search), ["c1/m5", "c1/m4", "c1/m3", "c1/m2", "c1/m1"])
        XCTAssertEqual(source.pagesRead, 3)
        XCTAssertFalse(search.isIncomplete)
    }

    func testLaterSearchReadsOnlyChangesAndHidesDeletedMessages() async throws {
        source.server["c1"] = [text("a", "wifi one", at: 1_000), text("b", "wifi two", at: 2_000)]
        try await indexOnce()
        let pages = source.pagesRead

        source.answers = false
        source.server["c1"] = [
            tombstone("a", at: 1_000, deletedAt: 9_000),
            text("b", "no longer", at: 2_000, editedAt: 9_000),
            text("c", "wifi three", at: 9_000)
        ]
        let search = makeSearch()
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("listening") { source.listeners.count == MessageChange.allCases.count }
        try await wait("query done") { search.resultsQuery == search.query }
        // The server hasn't said yet what was deleted.
        XCTAssertEqual(ids(search), [])
        XCTAssertTrue(search.isWorking)

        source.answerAll()
        try await wait("changes") { !search.isWorking && ids(search) == ["c1/c"] }
        XCTAssertEqual(source.pagesRead, pages)
    }

    func testMessageDeletedWhileSearchingDisappears() async throws {
        source.server["c1"] = [text("a", "wifi", at: 1_000)]
        let search = makeSearch()
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("result") { ids(search) == ["c1/a"] && !search.isWorking }
        source.server["c1"] = [tombstone("a", deletedAt: 5_000)]
        source.answerAll()
        try await wait("gone") { search.results.isEmpty }
    }

    func testChatTheUserLeftDisappearsWithItsFile() async throws {
        source.server["c1"] = [text("a", "wifi")]
        let search = makeSearch()
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("saved") { !search.isWorking && store.load(uid: "me", chatId: "c1") != nil }
        search.search("wifi", uid: "me", chatIds: [])
        try await wait("gone") { search.results.isEmpty && store.load(uid: "me", chatId: "c1") == nil }
        XCTAssertTrue(source.listeners.isEmpty)
    }

    func testRefusedChatIsNotSearched() async throws {
        source.device["c1"] = [text("a", "wifi")]
        source.error = MessageSearchError.notAllowed
        let search = makeSearch()
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("refused") { !search.isWorking }
        XCTAssertTrue(search.results.isEmpty)
        XCTAssertTrue(search.isIncomplete)
    }

    func testOfflineSearchesWhatIsOnTheDevice() async throws {
        source.device["c1"] = [text("a", "wifi")]
        source.error = URLError(.notConnectedToInternet)
        let search = makeSearch()
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("offline") { ids(search) == ["c1/a"] && !search.isWorking }
        XCTAssertTrue(search.isIncomplete)
        XCTAssertNil(store.load(uid: "me", chatId: "c1"))
    }

    func testSavedMessagesAreSearchedWhenTheServerDoesNotAnswer() async throws {
        source.server["c1"] = [text("a", "wifi")]
        try await indexOnce()
        source.answers = false
        let search = makeSearch(offlineDelay: .milliseconds(50))
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("offline") { ids(search) == ["c1/a"] }
        XCTAssertTrue(search.isIncomplete)
        source.answerAll()
        try await wait("online again") { !search.isIncomplete }
    }

    func testStopEndsListening() async throws {
        source.server["c1"] = [text("a", "wifi")]
        let search = makeSearch()
        search.search("wifi", uid: "me", chatIds: ["c1"])
        try await wait("result") { !search.isWorking }
        search.search("", uid: "me", chatIds: ["c1"])
        XCTAssertTrue(source.listeners.isEmpty)
        XCTAssertTrue(search.results.isEmpty)
        XCTAssertNil(search.query)
    }

    func testStoreKeepsOnlyThisAccountsChats() {
        let index = ChatSearchIndex()
        store.save(index, uid: "me", chatId: "c1")
        store.save(index, uid: "me", chatId: "c2")
        store.save(index, uid: "you", chatId: "c1")
        store.removeAll(exceptUid: "me", chatIds: ["c1"])
        XCTAssertNotNil(store.load(uid: "me", chatId: "c1"))
        XCTAssertNil(store.load(uid: "me", chatId: "c2"))
        XCTAssertNil(store.load(uid: "you", chatId: "c1"))
    }
}
