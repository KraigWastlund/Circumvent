import XCTest
@testable import Circumvent

final class MessageDraftStoreTests: XCTestCase {
    private let suite = "MessageDraftStoreTests"
    private var store: MessageDraftStore!

    override func setUp() {
        super.setUp()
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        store = MessageDraftStore(defaults: defaults)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testKeepsTextFormattingAndReply() {
        var text = RichText("Dinner at six 🍕\nBring salad ")
        text.updateStyle(in: NSRange(location: 0, length: 6)) { $0.bold = true }
        text.updateParagraphs(in: NSRange(location: 20, length: 0)) { $0.list = .bullet }
        let draft = MessageDraft(text, replyToId: "original", restoredReplyIds: ["reply"], plainMentions: ["will"])
        store.save(draft, chatId: "chat", uid: "me")

        let loaded = store.load(chatId: "chat", uid: "me")
        XCTAssertEqual(loaded, draft)
        XCTAssertEqual(loaded?.richText, text)
    }

    func testEachChatAndPersonHasTheirOwn() {
        store.save(MessageDraft(RichText("One")), chatId: "a", uid: "me")
        store.save(MessageDraft(RichText("Two")), chatId: "b", uid: "me")
        XCTAssertEqual(store.load(chatId: "a", uid: "me")?.text, "One")
        XCTAssertEqual(store.load(chatId: "b", uid: "me")?.text, "Two")
        XCTAssertNil(store.load(chatId: "a", uid: "other"))
    }

    func testSendingOrClearingRemovesIt() {
        for blank in ["", " \n"] {
            store.save(MessageDraft(RichText("Hello")), chatId: "a", uid: "me")
            store.save(MessageDraft(RichText(blank), replyToId: "original"), chatId: "a", uid: "me")
            XCTAssertNil(store.load(chatId: "a", uid: "me"))
        }
    }

    func testSignOutRemovesOnlyDrafts() {
        store.defaults.set("kept", forKey: "other")
        store.save(MessageDraft(RichText("One")), chatId: "a", uid: "me")
        store.save(MessageDraft(RichText("Two")), chatId: "b", uid: "me")
        store.removeAll()
        XCTAssertNil(store.load(chatId: "a", uid: "me"))
        XCTAssertNil(store.load(chatId: "b", uid: "me"))
        XCTAssertEqual(store.defaults.string(forKey: "other"), "kept")
    }
}
