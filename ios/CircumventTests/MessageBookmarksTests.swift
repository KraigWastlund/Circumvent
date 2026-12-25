import FirebaseFirestore
import XCTest
@testable import Circumvent

final class MessageBookmarksTests: XCTestCase {
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func message(type: MessageType = .text, deleted: Bool = false) -> Message {
        Message(id: "m", chatId: "c1", senderId: "bob", type: type, text: "Hi", createdAt: at(1), isDeleted: deleted)
    }

    func testOnlyLiveSentMessagesCanBeBookmarked() {
        for type in [MessageType.text, .image, .video, .audio] {
            XCTAssertTrue(MessageBookmarks.canBookmark(message(type: type)))
        }
        XCTAssertFalse(MessageBookmarks.canBookmark(message(deleted: true)))
        XCTAssertFalse(MessageBookmarks.canBookmark(message(type: .memberAdded)))
        var sending = message()
        sending.isSending = true
        XCTAssertFalse(MessageBookmarks.canBookmark(sending))
    }

    func testBookmarksInChatsThatWereLeftAreNotShown() {
        let kept = MessageBookmark(id: "a", chatId: "c1", createdAt: at(2))
        let left = MessageBookmark(id: "b", chatId: "c2", createdAt: at(1))
        XCTAssertEqual(MessageBookmarks.shown([kept, left], chatIds: ["c1"]), [kept])
    }

    func testMapping() {
        XCTAssertEqual(
            FirestoreMapper.bookmark(id: "m", data: ["chatId": "c1", "createdAt": Timestamp(date: at(2))]),
            MessageBookmark(id: "m", chatId: "c1", createdAt: at(2))
        )
        XCTAssertNil(FirestoreMapper.bookmark(id: "m", data: ["createdAt": Timestamp(date: at(2))]))
        XCTAssertNil(FirestoreMapper.bookmark(id: "m", data: ["chatId": "c1"]))
    }

    // MARK: Mark as Unread

    private func chat(lastSender: String? = "bob", readAt: TimeInterval? = 60, markedAt: TimeInterval?) -> Chat {
        Chat(
            id: "c1", memberIds: ["alice", "bob"], createdBy: "alice", createdAt: at(1), updatedAt: at(50),
            lastMessageSenderId: lastSender,
            lastMessageAt: lastSender == nil ? nil : at(50),
            lastReadAt: readAt.map { ["alice": at($0)] } ?? [:],
            markedUnreadAt: markedAt.map { ["alice": at($0)] } ?? [:]
        )
    }

    func testMarkedChatIsUnreadUntilItIsRead() {
        func isUnread(_ chat: Chat) -> Bool { ReadReceiptLogic.isUnread(chat: chat, currentUid: "alice") }
        XCTAssertFalse(isUnread(chat(markedAt: nil)))
        XCTAssertTrue(isUnread(chat(markedAt: 61)))
        XCTAssertFalse(isUnread(chat(readAt: 62, markedAt: 61)))
        // Also when they wrote last, or never read it.
        XCTAssertTrue(isUnread(chat(lastSender: "alice", markedAt: 61)))
        XCTAssertTrue(isUnread(chat(lastSender: "alice", readAt: nil, markedAt: 61)))
        XCTAssertFalse(isUnread(chat(lastSender: nil, markedAt: 61)))
        // Only for the person who marked it.
        XCTAssertFalse(ReadReceiptLogic.isUnread(chat: chat(lastSender: "bob", markedAt: 61), currentUid: "bob"))
    }

    func testMarkedChatCountsInTheBadgeUnlessMuted() {
        var marked = chat(markedAt: 61)
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: [marked], currentUid: "alice"), 1)
        marked.mutedBy = ["alice": true]
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: [marked], currentUid: "alice"), 0)
    }

    func testMarkIsMappedFromTheChat() {
        let chat = FirestoreMapper.chat(id: "c1", data: [
            "memberIds": ["alice", "bob"], "isGroup": false, "createdBy": "alice",
            "createdAt": Timestamp(date: at(1)), "updatedAt": Timestamp(date: at(1)),
            "markedUnreadAt": ["alice": Timestamp(date: at(61))]
        ])
        XCTAssertEqual(chat?.markedUnreadAt, ["alice": at(61)])
    }
}
