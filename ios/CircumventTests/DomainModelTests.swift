import XCTest
@testable import Circumvent

final class DomainModelTests: XCTestCase {
    func testTapbackEmojiMapping() {
        XCTAssertEqual(Tapback.thumbsUp.emoji, "👍")
        XCTAssertEqual(Tapback.heart.emoji, "❤️")
        XCTAssertEqual(Tapback.laugh.emoji, "😂")
        XCTAssertEqual(Tapback.quickPicks.map(\.emoji), ["👍", "❤️", "😂", "👎", "😮", "😢", "🙏", "🎉", "👏"])
    }

    func testMessageTypeCases() {
        XCTAssertEqual(Set(MessageType.allCases.map(\.rawValue)), ["text", "image", "video", "audio", "memberAdded", "listChange"])
    }

    func testChatMembershipAndTitle() {
        let chat = Chat(
            id: "chat-1",
            memberIds: ["alice", "bob"],
            title: "Family",
            createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 2)
        )

        XCTAssertTrue(chat.isMember("alice"))
        XCTAssertFalse(chat.isMember("cara"))
        XCTAssertEqual(chat.displayTitle, "Family")

        let untitled = Chat(
            id: "chat-2",
            memberIds: ["alice", "bob"],
            createdBy: "alice",
            createdAt: Date(),
            updatedAt: Date()
        )
        XCTAssertEqual(untitled.displayTitle, "Chat")
    }

    func testPreviewTextHelpers() {
        let text = sampleMessage(type: .text, text: "  Dinner at 6  ")
        XCTAssertEqual(MessageHelpers.previewText(for: text), "Dinner at 6")

        let empty = sampleMessage(type: .text, text: "   ")
        XCTAssertEqual(MessageHelpers.previewText(for: empty), "New message")

        XCTAssertEqual(MessageHelpers.previewText(for: sampleMessage(type: .image)), "Photo")
        XCTAssertEqual(MessageHelpers.previewText(for: sampleMessage(type: .video)), "Video")
        XCTAssertEqual(MessageHelpers.previewText(for: sampleMessage(type: .audio)), "Voice message")
    }

    func testTapbackAndReadReceiptHelpers() {
        let original = sampleMessage(type: .text, text: "Hi")
        let reacted = MessageHelpers.applyingTapback(.heart, from: "bob", to: original)
        XCTAssertEqual(reacted.tapbacks["bob"], .heart)

        let cleared = MessageHelpers.removingTapback(from: "bob", on: reacted)
        XCTAssertNil(cleared.tapbacks["bob"])

        let readAt = Date(timeIntervalSince1970: 50)
        let read = MessageHelpers.markingRead(original, by: "bob", at: readAt)
        XCTAssertTrue(MessageHelpers.isRead(read, by: "bob"))
        XCTAssertEqual(read.readReceipts, [ReadReceipt(userId: "bob", readAt: readAt)])

        let updatedRead = MessageHelpers.markingRead(read, by: "bob", at: Date(timeIntervalSince1970: 80))
        XCTAssertEqual(updatedRead.readReceipts.count, 1)
        XCTAssertEqual(updatedRead.readReceipts.first?.readAt, Date(timeIntervalSince1970: 80))
    }

    private func sampleMessage(type: MessageType, text: String? = nil) -> Message {
        Message(
            id: "msg-1",
            chatId: "chat-1",
            senderId: "alice",
            type: type,
            text: text,
            mediaPath: type == .text ? nil : "chats/chat-1/media/file",
            createdAt: Date(timeIntervalSince1970: 10)
        )
    }

    func testCopyableTextOnlyForLiveTextMessages() {
        func message(_ type: MessageType, _ text: String?, deleted: Bool = false) -> Message {
            Message(id: "m", chatId: "c", senderId: "a", type: type, text: text,
                    createdAt: Date(timeIntervalSince1970: 0), isDeleted: deleted)
        }
        XCTAssertEqual(MessageHelpers.copyableText(for: message(.text, " Hi\nthere ")), "Hi\nthere")
        XCTAssertNil(MessageHelpers.copyableText(for: message(.text, "  ")))
        XCTAssertNil(MessageHelpers.copyableText(for: message(.text, "Hi", deleted: true)))
        XCTAssertNil(MessageHelpers.copyableText(for: message(.image, nil)))
        XCTAssertNil(MessageHelpers.copyableText(for: message(.audio, nil)))
        XCTAssertNil(MessageHelpers.copyableText(for: message(.memberAdded, "Kraig added Logan")))
    }
}
