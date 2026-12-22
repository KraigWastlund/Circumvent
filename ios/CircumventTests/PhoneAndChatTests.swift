import XCTest
@testable import Circumvent

final class PhoneAndChatTests: XCTestCase {
    func testUSPhoneNormalizationAndFormatting() {
        XCTAssertEqual(PhoneNumberNormalizer.normalize("(555) 010-0123"), "+15550100123")
        XCTAssertEqual(PhoneNumberNormalizer.normalize("5550100123"), "+15550100123")
        XCTAssertEqual(PhoneNumberNormalizer.normalize("1-555-010-0123"), "+15550100123")
        XCTAssertEqual(PhoneNumberNormalizer.normalize("+1 555 010 0123"), "+15550100123")
        XCTAssertEqual(PhoneNumberNormalizer.formatForDisplay("5550100123"), "(555) 010-0123")
        XCTAssertEqual(PhoneNumberNormalizer.prettyE164("+15550100123"), "(555) 010-0123")
    }

    func testInternationalPhoneNormalization() {
        XCTAssertEqual(PhoneNumberNormalizer.normalize("+44 7700 900123"), "+447700900123")
        XCTAssertNil(PhoneNumberNormalizer.normalize("12345"))
        XCTAssertNil(PhoneNumberNormalizer.normalize(""))
        XCTAssertTrue(PhoneNumberNormalizer.isValidE164("+15550100123"))
        XCTAssertFalse(PhoneNumberNormalizer.isValidE164("5550100123"))
    }

    func testDeterministicDirectChatIdentity() {
        XCTAssertEqual(ChatIdentity.dmKey("bob", "alice"), "alice_bob")
        XCTAssertEqual(ChatIdentity.dmKey("alice", "bob"), "alice_bob")
        XCTAssertEqual(ChatIdentity.sortedMemberIds(["bob", "alice", "bob"]), ["alice", "bob"])
        XCTAssertTrue(ChatIdentity.isDirectChat(memberIds: ["alice", "bob"], title: nil))
        XCTAssertFalse(ChatIdentity.isDirectChat(memberIds: ["alice", "bob"], title: "Family"))
        XCTAssertFalse(ChatIdentity.isDirectChat(memberIds: ["alice", "bob", "cara"], title: nil))
    }

    func testChatTitleResolutionAndSorting() {
        let older = Chat(
            id: "alice_bob",
            memberIds: ["alice", "bob"],
            memberPhones: ["alice": "+15550100100", "bob": "+15550100101"],
            isGroup: false,
            dmKey: "alice_bob",
            createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 10)
        )
        let newer = Chat(
            id: "group-1",
            memberIds: ["alice", "bob", "cara"],
            isGroup: true,
            title: "Family",
            createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 2),
            updatedAt: Date(timeIntervalSince1970: 20)
        )
        let profiles = [
            "bob": PublicProfile(uid: "bob", displayName: "Bob", avatarColor: "#2E6150", updatedAt: Date())
        ]

        XCTAssertEqual(ChatIdentity.displayTitle(for: older, currentUid: "alice", profiles: profiles), "Bob")
        XCTAssertEqual(ChatIdentity.displayTitle(for: newer, currentUid: "alice", profiles: profiles), "Family")
        XCTAssertEqual(ChatIdentity.sortedChats([older, newer]).map(\.id), ["group-1", "alice_bob"])
        XCTAssertEqual(ChatIdentity.otherMemberId(in: older, currentUid: "alice"), "bob")
    }

    func testAvatarInitials() {
        XCTAssertEqual(AvatarPalette.initials(from: "Kraig Wastlund"), "KW")
        XCTAssertEqual(AvatarPalette.initials(from: "Mom"), "M")
        XCTAssertEqual(AvatarPalette.initials(from: "  "), "?")
    }
}
