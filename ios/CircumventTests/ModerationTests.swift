import XCTest
@testable import Circumvent

final class ModerationTests: XCTestCase {
    private func chat(isGroup: Bool, members: [String] = ["me", "bob"], createdBy: String = "me") -> Chat {
        Chat(id: "c", memberIds: members, isGroup: isGroup, createdBy: createdBy, createdAt: Date(), updatedAt: Date())
    }

    private func message(from sender: String, type: MessageType = .text, isDeleted: Bool = false) -> Message {
        var message = Message(id: "m", chatId: "c", senderId: sender, type: type, text: "Hi", createdAt: Date())
        message.isDeleted = isDeleted
        return message
    }

    func testOnlyTheCreatorCanRemoveSomeoneElse() {
        let group = chat(isGroup: true, members: ["me", "bob", "cara"])
        XCTAssertTrue(GroupMembership.canRemove("bob", from: group, currentUid: "me"))
        XCTAssertFalse(GroupMembership.canRemove("me", from: group, currentUid: "me"))
        XCTAssertFalse(GroupMembership.canRemove("cara", from: group, currentUid: "bob"))
        XCTAssertFalse(GroupMembership.canRemove("gone", from: group, currentUid: "me"))
        XCTAssertFalse(GroupMembership.canRemove("bob", from: group, currentUid: nil))
        XCTAssertFalse(GroupMembership.canRemove("bob", from: chat(isGroup: false), currentUid: "me"))
    }

    func testRemovingKeepsEveryoneElse() {
        let phones = ["me": "1", "bob": "2", "cara": "3"]
        let change = GroupMembership.removing("bob", memberIds: ["me", "bob", "cara"], memberPhones: phones)
        XCTAssertEqual(change?.memberIds, ["me", "cara"])
        XCTAssertEqual(change?.memberPhones, ["me": "1", "cara": "3"])
        XCTAssertNil(GroupMembership.removing("bob", memberIds: ["me", "cara"], memberPhones: phones))
    }

    func testBlockedPersonOnlyInOneToOneChats() {
        let blocked = { (chat: Chat?, uids: [String]) in
            ModerationLogic.blockedPerson(in: chat, currentUid: "me", blockedUids: uids)
        }
        XCTAssertEqual(blocked(chat(isGroup: false), ["bob"]), "bob")
        XCTAssertNil(blocked(chat(isGroup: false), ["cara"]))
        XCTAssertNil(blocked(chat(isGroup: true), ["bob"]))
        XCTAssertNil(blocked(nil, ["bob"]))
    }

    func testCanReportOnlyOtherPeoplesLiveMessages() {
        XCTAssertTrue(ModerationLogic.canReport(message(from: "bob"), currentUid: "me"))
        XCTAssertFalse(ModerationLogic.canReport(message(from: "me"), currentUid: "me"))
        XCTAssertFalse(ModerationLogic.canReport(message(from: "bob", isDeleted: true), currentUid: "me"))
        XCTAssertFalse(ModerationLogic.canReport(message(from: "system", type: .memberAdded), currentUid: "me"))
        XCTAssertFalse(ModerationLogic.canReport(message(from: "bob"), currentUid: nil))
    }

    func testReportNoteIsTrimmedAndFitsTheServerLimit() {
        XCTAssertEqual(ReportTarget.note("  Look at this \n"), "Look at this")
        let long = ReportTarget.note(String(repeating: "😀", count: 900))
        XCTAssertEqual(long.utf16.count, ReportTarget.maximumNoteLength)
    }

    /// Wire values shared with REPORT_REASONS in firebase/functions/src/moderation.ts.
    func testReportReasonWireValues() {
        XCTAssertEqual(ReportReason.allCases.map(\.rawValue), ["harassment", "sexual", "violence", "spam", "other"])
    }
}
