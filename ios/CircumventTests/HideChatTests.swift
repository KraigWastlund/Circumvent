import FirebaseFirestore
import XCTest
@testable import Circumvent

final class HideChatTests: XCTestCase {
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func chat(
        id: String = "c1", members: [String] = ["alice", "bob"], isGroup: Bool = false, title: String? = nil,
        lastMessageAt: TimeInterval? = 50, hiddenAt: TimeInterval? = nil
    ) -> Chat {
        Chat(
            id: id, memberIds: members, isGroup: isGroup, title: title,
            createdBy: "alice", createdAt: at(1), updatedAt: at(50),
            lastMessageText: "Hi", lastMessageSenderId: "bob", lastMessageAt: lastMessageAt.map(at),
            hiddenAt: hiddenAt.map { ["alice": at($0)] } ?? [:]
        )
    }

    func testIsHiddenOnlyForThatPersonUntilTheNextMessage() {
        XCTAssertFalse(chat().isHidden(for: "alice"))
        XCTAssertTrue(chat(hiddenAt: 50).isHidden(for: "alice"))
        XCTAssertFalse(chat(hiddenAt: 50).isHidden(for: "bob"))
        XCTAssertFalse(chat(lastMessageAt: 51, hiddenAt: 50).isHidden(for: "alice"))
        XCTAssertTrue(chat(lastMessageAt: nil, hiddenAt: 50).isHidden(for: "alice"))
    }

    func testANewerMessageBringsBackTheSameChat() {
        var hidden = chat(hiddenAt: 51)
        hidden.lastMessageAt = at(60)
        hidden.lastMessageText = "Back"
        XCTAssertFalse(hidden.isHidden(for: "alice"))
        XCTAssertTrue(ReadReceiptLogic.isUnread(chat: hidden, currentUid: "alice"))
        XCTAssertEqual(hidden.id, "c1")
        XCTAssertEqual(hidden.memberIds, ["alice", "bob"])
    }

    /// Firestore's times are finer than `Date`: the saved time must still not be before the message.
    func testSavedTimeHidesTheLastMessageButNotTheNext() throws {
        for nanoseconds: Int32 in [0, 1_000, 123_456_000, 999_999_000] {
            let sent = Timestamp(seconds: 1_798_000_000, nanoseconds: nanoseconds)
            var hidden = chat()
            hidden.lastMessageAt = sent.dateValue()
            let saved = Timestamp(date: try XCTUnwrap(hidden.timeToHide))
            XCTAssertEqual(saved.compare(sent), .orderedDescending)
            hidden.hiddenAt = ["alice": saved.dateValue()]
            XCTAssertTrue(hidden.isHidden(for: "alice"))
            hidden.lastMessageAt = sent.dateValue().addingTimeInterval(0.01)
            XCTAssertFalse(hidden.isHidden(for: "alice"))
        }
        XCTAssertNil(chat(lastMessageAt: nil).timeToHide)
    }

    func testHiddenChatIsNotUnreadAndNotInTheBadge() {
        var hidden = chat(hiddenAt: 51)
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: [chat()], currentUid: "alice"), 1)
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: [hidden], currentUid: "alice"), 0)
        hidden.markedUnreadAt = ["alice": at(52)]
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: [hidden], currentUid: "alice"), 0)
    }

    /// How another device of the same person learns about it.
    func testHiddenTimeIsMappedFromTheChat() {
        var data: [String: Any] = [
            "memberIds": ["alice", "bob"], "isGroup": false, "createdBy": "alice",
            "createdAt": Timestamp(date: at(1)), "updatedAt": Timestamp(date: at(1)),
            "lastMessageAt": Timestamp(date: at(50)),
            "hiddenAt": ["alice": Timestamp(date: at(51))]
        ]
        let hidden = FirestoreMapper.chat(id: "c1", data: data)
        XCTAssertEqual(hidden?.hiddenAt, ["alice": at(51)])
        XCTAssertEqual(hidden?.isHidden(for: "alice"), true)
        data["hiddenAt"] = nil
        XCTAssertEqual(FirestoreMapper.chat(id: "c1", data: data)?.hiddenAt, [:])
    }

    func testStartingADeletedGroupAgainFindsIt() {
        let trio = ["alice", "bob", "cara"]
        let hidden = chat(members: trio, isGroup: true, title: "Family", hiddenAt: 51)
        func found(_ chats: [Chat], _ uids: [String] = ["cara", "bob"], title: String = "") -> String? {
            ChatIdentity.hiddenGroup(in: chats, currentUid: "alice", recipientUids: uids, enteredTitle: title)?.id
        }
        XCTAssertEqual(found([hidden]), "c1")
        XCTAssertEqual(found([hidden], title: " Family "), "c1")
        XCTAssertNil(found([hidden], title: "Trip"))
        XCTAssertNil(found([hidden], ["bob"]))
        // A group that is still in the list: a second one with the same people is wanted.
        XCTAssertNil(found([chat(members: trio, isGroup: true, title: "Family")]))
        // One other person without a name means the 1:1 chat, not a group of two.
        let pair = chat(isGroup: true, title: "Us", hiddenAt: 51)
        XCTAssertNil(found([pair], ["bob"]))
        XCTAssertEqual(found([pair], ["bob"], title: "Us"), "c1")
    }
}
