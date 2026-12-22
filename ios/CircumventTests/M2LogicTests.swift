import SwiftUI
import XCTest
@testable import Circumvent

final class M2LogicTests: XCTestCase {
    func testTypingExpiryAndCopy() {
        let now = Date(timeIntervalSince1970: 100)
        let typingAt = [
            "brenda": now.addingTimeInterval(-2),
            "logan": now.addingTimeInterval(-7),
            "me": now
        ]
        XCTAssertEqual(
            TypingPresence.activeTypistIds(typingAt: typingAt, excluding: "me", now: now),
            ["brenda"]
        )
        XCTAssertEqual(TypingPresence.indicatorText(names: ["Brenda"]), "Brenda is typing…")
        XCTAssertEqual(TypingPresence.indicatorText(names: ["Brenda", "Logan"]), "2 people are typing…")
        XCTAssertTrue(TypingPresence.shouldPublish(lastPublishedAt: nil, now: now))
        XCTAssertFalse(TypingPresence.shouldPublish(lastPublishedAt: now.addingTimeInterval(-1), now: now))
        XCTAssertTrue(TypingPresence.shouldPublish(lastPublishedAt: now.addingTimeInterval(-3), now: now))
    }

    func testUnreadAndReadReceiptCopy() {
        let lastAt = Date(timeIntervalSince1970: 50)
        var chat = Chat(
            id: "alice_bob",
            memberIds: ["alice", "bob"],
            createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: lastAt,
            lastMessageText: "Hi",
            lastMessageSenderId: "bob",
            lastMessageAt: lastAt
        )
        XCTAssertTrue(ReadReceiptLogic.isUnread(chat: chat, currentUid: "alice"))
        chat.lastReadAt["alice"] = lastAt
        XCTAssertFalse(ReadReceiptLogic.isUnread(chat: chat, currentUid: "alice"))
        XCTAssertFalse(ReadReceiptLogic.isUnread(chat: chat, currentUid: "bob"))

        let outgoing = Message(
            id: "m1",
            chatId: chat.id,
            senderId: "alice",
            type: .text,
            text: "Hello",
            createdAt: Date(timeIntervalSince1970: 40)
        )
        chat.lastMessageSenderId = "alice"
        chat.lastReadAt["bob"] = Date(timeIntervalSince1970: 41)
        XCTAssertEqual(
            ReadReceiptLogic.statusText(
                for: outgoing,
                messages: [outgoing],
                chat: chat,
                currentUid: "alice",
                names: ["bob": "Bob"]
            ),
            "Read"
        )

        chat.isGroup = true
        chat.memberIds = ["alice", "bob", "cara"]
        chat.lastReadAt["cara"] = Date(timeIntervalSince1970: 42)
        XCTAssertEqual(
            ReadReceiptLogic.statusText(
                for: outgoing,
                messages: [outgoing],
                chat: chat,
                currentUid: "alice",
                names: ["bob": "Brenda", "cara": "Logan"]
            ),
            "Read by Brenda, Logan"
        )
        XCTAssertEqual(ReadReceiptLogic.unreadChatCount(chats: [chat], currentUid: "cara"), 1)
    }

    func testTapbackToggleAndAggregation() {
        XCTAssertEqual(TapbackLogic.toggled(nil, tapped: .heart), .heart)
        XCTAssertNil(TapbackLogic.toggled(.heart, tapped: .heart))
        XCTAssertEqual(TapbackLogic.toggled(.heart, tapped: .laugh), .laugh)

        let reacted = TapbackLogic.applying(.heart, from: "bob", to: [:])
        XCTAssertEqual(reacted["bob"], .heart)
        let switched = TapbackLogic.applying(.laugh, from: "bob", to: reacted)
        XCTAssertEqual(switched["bob"], .laugh)
        let cleared = TapbackLogic.applying(.laugh, from: "bob", to: switched)
        XCTAssertNil(cleared["bob"])

        let aggregates = TapbackLogic.aggregates(
            from: ["bob": .heart, "cara": .heart, "alice": .laugh],
            currentUid: "alice"
        )
        XCTAssertEqual(aggregates.map(\.tapback), [.heart, .laugh])
        XCTAssertEqual(aggregates.first?.count, 2)
        XCTAssertEqual(aggregates.last?.includesCurrentUser, true)
        XCTAssertEqual(Tapback.fromWire("❤️"), .heart)
    }

    func testNotificationRouting() {
        XCTAssertEqual(NotificationRouting.chatId(from: ["chatId": "alice_bob"]), "alice_bob")
        XCTAssertTrue(NotificationRouting.shouldSuppressForegroundBanner(viewingChatId: "c1", payloadChatId: "c1"))
        XCTAssertFalse(NotificationRouting.shouldSuppressForegroundBanner(viewingChatId: "c1", payloadChatId: "c2"))
        XCTAssertFalse(NotificationRouting.shouldSuppressForegroundBanner(viewingChatId: nil, payloadChatId: "c1"))
    }
}

/// Issue #22: long drafts must not be cropped in the composer.
@MainActor
final class ComposerTextFieldTests: XCTestCase {
    private func height(lines: Int) -> CGFloat {
        let text = Array(repeating: "Line", count: lines).joined(separator: "\n")
        let host = UIHostingController(
            rootView: ComposerTextField(text: .constant(text))
                .environment(\.verticalSizeClass, .regular)
                .environment(\.dynamicTypeSize, .large)
        )
        return host.sizeThatFits(in: CGSize(width: 250, height: 2000)).height
    }

    func testFieldGrowsToSevenLinesThenStops() {
        let one = height(lines: 1)
        let seven = height(lines: 7)
        XCTAssertGreaterThan(height(lines: 3), one)
        XCTAssertGreaterThan(seven, height(lines: 6))
        // Every one of the seven lines has its full height.
        XCTAssertGreaterThanOrEqual(seven - one, 6 * 20)
        XCTAssertEqual(height(lines: 8), seven, accuracy: 1)
        XCTAssertEqual(height(lines: 60), seven, accuracy: 1)
    }

    func testFewerLinesWhereSevenWouldNotFit() {
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: false, isAccessibilitySize: false), 7)
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: false, isAccessibilitySize: true), 4)
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: true, isAccessibilitySize: false), 3)
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: true, isAccessibilitySize: true), 1)
    }
}
