import XCTest
@testable import Circumvent

final class AccountDeletionTests: XCTestCase {
    private let gone = PublicProfile.deletedAccount(uid: "gone")

    private func chat(isGroup: Bool) -> Chat {
        Chat(
            id: "c", memberIds: isGroup ? ["me", "ann"] : ["gone", "me"],
            isGroup: isGroup, title: isGroup ? "Family" : nil,
            createdBy: "gone", createdAt: Date(), updatedAt: Date(),
            lastMessageText: "Hi", lastMessageSenderId: "gone"
        )
    }

    func testDirectChatWithDeletedPersonHasATitle() {
        let direct = chat(isGroup: false)
        XCTAssertEqual(
            ChatIdentity.displayTitle(for: direct, currentUid: "me", profiles: ["gone": gone]), "Deleted account")
    }

    func testGroupPreviewUsesTheWholeLabel() {
        XCTAssertEqual(
            ChatListRowLogic.senderLabel(
                for: chat(isGroup: true), currentUid: "me", profiles: ["gone": gone]),
            "Deleted account"
        )
    }

    func testWarningSaysWhatStaysAndThatItIsPermanent() {
        XCTAssertTrue(AccountDeletion.warning.contains("Messages and photos you already sent stay"))
        XCTAssertTrue(AccountDeletion.warning.contains("can't be undone"))
        XCTAssertFalse(AccountDeletion.warning.contains("\n"))
    }
}
