import Intents
import UserNotifications
import XCTest
@testable import Circumvent

final class DirectMessageNotificationTests: XCTestCase {
    private let push: [AnyHashable: Any] = [
        "chatId": "alice_bob", "messageId": "m1", "senderId": "alice", "type": "text",
        "directMessage": "true", "senderPhotoURL": "https://firebasestorage.googleapis.com/a.jpg",
        "senderColor": "#C45C26"
    ]

    func testReadsTheSenderFromADirectMessage() throws {
        let message = try XCTUnwrap(DirectMessageNotification(title: "Alice", userInfo: push))
        XCTAssertEqual(message.chatId, "alice_bob")
        XCTAssertEqual(message.senderId, "alice")
        XCTAssertEqual(message.photoURL?.absoluteString, "https://firebasestorage.googleapis.com/a.jpg")
        XCTAssertEqual(message.colorHex, "#C45C26")
    }

    func testOtherPushesStayAsTheyAre() {
        var group = push
        group["directMessage"] = nil
        XCTAssertNil(DirectMessageNotification(title: "Family", userInfo: group))
        var unknownSender = push
        unknownSender["senderId"] = nil
        XCTAssertNil(DirectMessageNotification(title: "Alice", userInfo: unknownSender))
    }

    func testPhotoAndColorAreOptional() throws {
        var plain = push
        plain["senderPhotoURL"] = "http://example.com/a.jpg"
        plain["senderColor"] = nil
        let message = try XCTUnwrap(DirectMessageNotification(title: "Alice", userInfo: plain))
        XCTAssertNil(message.photoURL)
        XCTAssertEqual(message.colorHex, AvatarPalette.colors[0])
    }

    func testIntentNamesTheSenderAndChatButNotTheText() throws {
        let message = try XCTUnwrap(DirectMessageNotification(title: "Alice", userInfo: push))
        let intent = message.intent(avatar: message.initialsAvatar())
        XCTAssertEqual(intent.sender?.displayName, "Alice")
        XCTAssertEqual(intent.sender?.customIdentifier, "alice")
        XCTAssertNotNil(intent.sender?.image)
        XCTAssertEqual(intent.conversationIdentifier, "alice_bob")
        XCTAssertNil(intent.content)
    }

    /// Opening the chat, Reply and the alert sound all still depend on these.
    func testStyledNotificationKeepsWhatTheAppNeeds() throws {
        let content = UNMutableNotificationContent()
        content.title = "Alice"
        content.body = "Dinner at 6"
        content.categoryIdentifier = NotificationRouting.messageCategory
        content.threadIdentifier = "alice_bob"
        content.sound = UNNotificationSound(named: UNNotificationSoundName("chime.wav"))
        content.badge = 3
        content.userInfo = push
        let message = try XCTUnwrap(DirectMessageNotification(title: content.title, userInfo: push))
        let styled = try content.updating(from: message.intent(avatar: message.initialsAvatar()))
        XCTAssertEqual(styled.body, "Dinner at 6")
        XCTAssertEqual(styled.categoryIdentifier, NotificationRouting.messageCategory)
        XCTAssertEqual(styled.threadIdentifier, "alice_bob")
        XCTAssertEqual(styled.sound, content.sound)
        XCTAssertEqual(styled.badge, 3)
        XCTAssertEqual(NotificationRouting.chatId(from: styled.userInfo), "alice_bob")
    }

    func testPhotosAreMadeSmall() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 900), format: format)
            .jpegData(withCompressionQuality: 0.9) { $0.fill(CGRect(x: 0, y: 0, width: 1200, height: 900)) }
        let small = try XCTUnwrap(DirectMessageNotification.thumbnail(from: photo).flatMap(UIImage.init(data:)))
        XCTAssertEqual(max(small.size.width, small.size.height), 240)
        XCTAssertNil(DirectMessageNotification.thumbnail(from: Data("not an image".utf8)))
    }

    func testTheAppContainsTheExtension() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String], ["INSendMessageIntent"])
        let url = try XCTUnwrap(Bundle.main.builtInPlugInsURL?.appendingPathComponent("NotificationExtension.appex"))
        let plugIn = try XCTUnwrap(Bundle(url: url))
        XCTAssertEqual(plugIn.bundleIdentifier, "com.ktw.circumvent.notifications")
        // App Store Connect requires the same numbers in the app and its extensions.
        for key in ["CFBundleVersion", "CFBundleShortVersionString"] {
            XCTAssertEqual(
                plugIn.object(forInfoDictionaryKey: key) as? String,
                Bundle.main.object(forInfoDictionaryKey: key) as? String
            )
        }
    }
}
