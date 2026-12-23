import FirebaseFirestore
import XCTest
@testable import Circumvent

final class MessagePinsTests: XCTestCase {
    private func message(_ id: String, type: MessageType = .text, deleted: Bool = false) -> Message {
        Message(
            id: id, chatId: "c1", senderId: "alice", type: type, text: id,
            createdAt: Date(timeIntervalSince1970: 1_000), isDeleted: deleted
        )
    }

    private func pin(_ id: String) -> MessagePin {
        MessagePin(id: id, pinnedBy: "bob", pinnedAt: Date(timeIntervalSince1970: 2_000))
    }

    func testOnlyLiveMessagesCanBePinned() {
        for type in [MessageType.text, .image, .video, .audio] {
            XCTAssertTrue(MessagePins.canPin(message("m", type: type)))
        }
        XCTAssertFalse(MessagePins.canPin(message("m", deleted: true)))
        XCTAssertFalse(MessagePins.canPin(message("m", type: .memberAdded)))
    }

    func testPinsOfDeletedAndUnknownMessagesAreNotShown() {
        let known = ["new": message("new"), "gone": message("gone", deleted: true), "old": message("old")]
        let shown = MessagePins.shown([pin("new"), pin("gone"), pin("unknown"), pin("old")]) { known[$0] }
        XCTAssertEqual(shown.map(\.id), ["new", "old"])
    }

    func testLooksUpPinnedMessagesThatAreNotLoaded() {
        XCTAssertEqual(MessagePins.messagesNotLoaded([pin("a"), pin("old")], messages: [message("a")]), ["old"])
        XCTAssertEqual(MessagePins.messagesNotLoaded([], messages: [message("a")]), [])
    }

    func testPinnedByText() {
        XCTAssertEqual(MessagePins.pinnedByText(uid: "bob", currentUid: "bob", name: "Bob"), "Pinned by you")
        XCTAssertEqual(MessagePins.pinnedByText(uid: "bob", currentUid: "alice", name: "Bob"), "Pinned by Bob")
        XCTAssertEqual(MessagePins.pinnedByText(uid: "bob", currentUid: "alice", name: nil), "Pinned")
    }

    func testMapping() {
        let date = Date(timeIntervalSince1970: 2_000)
        XCTAssertEqual(
            FirestoreMapper.pin(id: "m1", data: ["pinnedBy": "bob", "pinnedAt": Timestamp(date: date)]),
            MessagePin(id: "m1", pinnedBy: "bob", pinnedAt: date)
        )
        XCTAssertNil(FirestoreMapper.pin(id: "m1", data: ["pinnedBy": "bob"]))
    }
}
