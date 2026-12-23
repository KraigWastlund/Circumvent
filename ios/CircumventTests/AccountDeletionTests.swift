import XCTest
@testable import Circumvent

final class AccountDeletionTests: XCTestCase {
    private let gone = PublicProfile.deletedAccount(uid: "gone")

    private func chat(isGroup: Bool, phone: String) -> Chat {
        Chat(
            id: "c", memberIds: isGroup ? ["me", "ann"] : ["gone", "me"],
            memberPhones: isGroup ? [:] : ["gone": phone, "me": "+15555550100"],
            isGroup: isGroup, title: isGroup ? "Family" : nil,
            createdBy: "gone", createdAt: Date(), updatedAt: Date(),
            lastMessageText: "Hi", lastMessageSenderId: "gone"
        )
    }

    func testDirectChatWithDeletedPersonHasATitle() {
        let direct = chat(isGroup: false, phone: AccountDeletion.deletedName)
        XCTAssertEqual(
            ChatIdentity.displayTitle(for: direct, currentUid: "me", profiles: ["gone": gone]), "Deleted account")
        // Before the profile listener answers, and in versions that don't know about deletion.
        XCTAssertEqual(ChatIdentity.displayTitle(for: direct, currentUid: "me", profiles: [:]), "Deleted account")
    }

    func testGroupPreviewUsesTheWholeLabel() {
        XCTAssertEqual(
            ChatListRowLogic.senderLabel(
                for: chat(isGroup: true, phone: ""), currentUid: "me", profiles: ["gone": gone]),
            "Deleted account"
        )
    }

    func testWarningSaysWhatStaysAndThatItIsPermanent() {
        XCTAssertTrue(AccountDeletion.warning.contains("Messages and photos you already sent stay"))
        XCTAssertTrue(AccountDeletion.warning.contains("can't be undone"))
        XCTAssertFalse(AccountDeletion.warning.contains("\n"))
    }
}
