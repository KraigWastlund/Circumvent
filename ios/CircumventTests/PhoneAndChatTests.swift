import FirebaseAuth
import FirebaseFirestore
import SwiftUI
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

    private func authError(_ code: AuthErrorCode, underlying: Error? = nil) -> NSError {
        var userInfo: [String: Any] = [NSLocalizedDescriptionKey: "Firebase developer text"]
        userInfo[NSUnderlyingErrorKey] = underlying
        return NSError(domain: AuthErrors.domain, code: code.rawValue, userInfo: userInfo)
    }

    func testSignInErrorsUsePlainMessages() {
        let expected: [(AuthErrorCode, String)] = [
            (.invalidVerificationCode, PhoneAuthErrorMessage.wrongCode),
            (.sessionExpired, PhoneAuthErrorMessage.expiredCode),
            (.tooManyRequests, PhoneAuthErrorMessage.tooManyTries),
            (.quotaExceeded, PhoneAuthErrorMessage.tooManyTries),
            (.networkError, PhoneAuthErrorMessage.noConnection),
            (.invalidPhoneNumber, PhoneAuthErrorMessage.badPhoneNumber),
        ]
        for (code, message) in expected {
            XCTAssertEqual(PhoneAuthErrorMessage.forVerifyingCode(authError(code)), message)
            XCTAssertEqual(PhoneAuthErrorMessage.forSendingCode(authError(code)), message)
        }
    }

    func testUnknownSignInErrorsHideFirebaseText() {
        XCTAssertEqual(PhoneAuthErrorMessage.forSendingCode(authError(.internalError)), PhoneAuthErrorMessage.sendFailed)
        XCTAssertEqual(PhoneAuthErrorMessage.forVerifyingCode(authError(.internalError)), PhoneAuthErrorMessage.verifyFailed)
    }

    func testSignInConnectionAndLocalErrors() {
        let offline = URLError(.notConnectedToInternet)
        XCTAssertEqual(PhoneAuthErrorMessage.forSendingCode(offline), PhoneAuthErrorMessage.noConnection)
        XCTAssertEqual(
            PhoneAuthErrorMessage.forVerifyingCode(authError(.internalError, underlying: offline)),
            PhoneAuthErrorMessage.noConnection
        )
        XCTAssertEqual(
            PhoneAuthErrorMessage.forVerifyingCode(PhoneAuthError.missingVerification),
            PhoneAuthError.missingVerification.errorDescription
        )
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

    func testDefaultGroupTitleForSmallGroups() {
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: ["Kraig", "Brenda"]), "Kraig, Brenda")
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: ["Kraig", "Brenda", "Logan"]), "Kraig, Brenda & Logan")
        // Four known names: show them all rather than "& 1 other".
        XCTAssertEqual(
            ChatIdentity.defaultGroupTitle(memberNames: ["Kraig", "Brenda", "Logan", "Mia"]),
            "Kraig, Brenda, Logan & Mia"
        )
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: ["  Kraig  ", "Brenda\n"]), "Kraig, Brenda")
    }

    func testDefaultGroupTitleForManyMembers() {
        let names: [String?] = ["Kraig", "Brenda", "Logan", "Mia", "Noah", "Ava"]
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: names), "Kraig, Brenda, Logan & 3 others")
        let sixteen: [String?] = (1...16).map { "Person \($0)" }
        let title = ChatIdentity.defaultGroupTitle(memberNames: sixteen)
        XCTAssertEqual(title, "Person 1, Person 2, Person 3 & 13 others")
        XCTAssertLessThanOrEqual(title.count, ChatIdentity.maxTitleLength)
    }

    func testDefaultGroupTitleWithMissingNames() {
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: ["Kraig", nil, "Logan"]), "Kraig, Logan & 1 other")
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: [nil, "Brenda"]), "Brenda & 1 other")
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: ["Kraig", "", "   ", nil]), "Kraig & 3 others")
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: [nil, nil, ""]), ChatIdentity.genericGroupTitle)
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: []), ChatIdentity.genericGroupTitle)
    }

    func testDefaultGroupTitleWithLongNamesStaysWithinLimit() {
        let long = String(repeating: "A", count: 40)
        let names: [String?] = [long + "1", long + "2", long + "3"]
        let title = ChatIdentity.defaultGroupTitle(memberNames: names)
        XCTAssertLessThanOrEqual(title.count, ChatIdentity.maxTitleLength)
        XCTAssertFalse(title.isEmpty)
        XCTAssertTrue(title.hasPrefix(long + "1"))
        XCTAssertTrue(title.hasSuffix("& 2 others"))

        let huge = String(repeating: "B", count: 200)
        let single = ChatIdentity.defaultGroupTitle(memberNames: [huge, huge])
        XCTAssertEqual(single.count, ChatIdentity.maxTitleLength)
        XCTAssertTrue(single.hasSuffix("… & 1 other"))
    }

    func testResolvedGroupTitlePrefersEnteredName() {
        XCTAssertEqual(ChatIdentity.resolvedGroupTitle(entered: "  Family  ", memberNames: ["Kraig", "Brenda"]), "Family")
        XCTAssertEqual(ChatIdentity.resolvedGroupTitle(entered: "   ", memberNames: ["Kraig", "Brenda"]), "Kraig, Brenda")
        XCTAssertEqual(ChatIdentity.resolvedGroupTitle(entered: nil, memberNames: ["Kraig", "Brenda", "Logan"]), "Kraig, Brenda & Logan")
        let entered = String(repeating: "x", count: 120)
        XCTAssertEqual(ChatIdentity.resolvedGroupTitle(entered: entered, memberNames: []).count, 80)
    }

    func testGroupTitleChanged() {
        XCTAssertFalse(ChatIdentity.groupTitleChanged(entered: "Family", current: "Family"))
        XCTAssertFalse(ChatIdentity.groupTitleChanged(entered: " Family ", current: "Family"))
        XCTAssertFalse(ChatIdentity.groupTitleChanged(entered: " ", current: nil))
        XCTAssertTrue(ChatIdentity.groupTitleChanged(entered: "Cousins", current: "Family"))
        XCTAssertTrue(ChatIdentity.groupTitleChanged(entered: "", current: "Family"))
        XCTAssertTrue(ChatIdentity.groupTitleChanged(entered: "Family", current: nil))
    }

    func testGroupTitleFieldFollowsRenamesButKeepsEdits() {
        XCTAssertEqual(ChatIdentity.groupTitleField(entered: "Family", previous: "Family", updated: "Cousins"), "Cousins")
        XCTAssertEqual(ChatIdentity.groupTitleField(entered: "", previous: nil, updated: "Cousins"), "Cousins")
        XCTAssertEqual(ChatIdentity.groupTitleField(entered: "Fam", previous: "Family", updated: "Cousins"), "Fam")
        XCTAssertEqual(ChatIdentity.groupTitleField(entered: "", previous: "Family", updated: "Cousins"), "")
    }

    func testMemberSearchQueryRules() {
        XCTAssertNil(MemberSearchLogic.searchableQuery(" a "))
        XCTAssertEqual(MemberSearchLogic.searchableQuery("  lo "), "lo")
        XCTAssertEqual(MemberSearchLogic.searchableQuery(String(repeating: "x", count: 50))?.count, 40)
    }

    func testMemberSearchCopyUsesAppName() {
        for text in [
            MemberSearchLogic.noResultsMessage(for: "Lo"),
            MemberDirectoryFailure.personNotFound.message,
            MemberDirectoryFailure.unavailable.message
        ] {
            XCTAssertTrue(text.contains("Yak Yak"), text)
        }
    }

    func testMemberNamesForDefaultTitleListsCreatorFirst() {
        let chat = Chat(
            id: "group-2",
            memberIds: ["alice", "bob", "cara"],
            isGroup: true,
            createdBy: "bob",
            createdAt: Date(),
            updatedAt: Date()
        )
        let profiles = [
            "alice": PublicProfile(uid: "alice", displayName: "Alice", avatarColor: "#2E6150", updatedAt: Date()),
            "bob": PublicProfile(uid: "bob", displayName: "Bob", avatarColor: "#2E6150", updatedAt: Date())
        ]
        let names = ChatIdentity.memberNamesForDefaultTitle(in: chat, profiles: profiles)
        XCTAssertEqual(names, ["Bob", "Alice", nil])
        XCTAssertEqual(ChatIdentity.defaultGroupTitle(memberNames: names), "Bob, Alice & 1 other")
        // Untitled legacy groups show the other members' names.
        XCTAssertEqual(ChatIdentity.displayTitle(for: chat, currentUid: "cara", profiles: profiles), "Alice, Bob")
        // Direct chats are unaffected by group naming.
        XCTAssertTrue(ChatIdentity.isDirectChat(memberIds: ["alice", "bob"], title: "   "))
    }

    func testAvatarInitials() {
        XCTAssertEqual(AvatarPalette.initials(from: "Kraig Wastlund"), "KW")
        XCTAssertEqual(AvatarPalette.initials(from: "Mom"), "M")
        XCTAssertEqual(AvatarPalette.initials(from: "  "), "?")
    }

    func testPresetColorsHaveTheirOwnNames() {
        XCTAssertEqual(AvatarPalette.presets.first, AvatarPalette.Preset(hex: "#2E6150", name: "Teal"))
        XCTAssertEqual(Set(AvatarPalette.presets.map(\.name)).count, AvatarPalette.presets.count)
        XCTAssertFalse(AvatarPalette.presets.contains { $0.name.isEmpty })
    }

    func testPickedColorsBecomeRRGGBB() throws {
        for preset in AvatarPalette.colors + ["#000000", "#FFFFFF", "#01FE80"] {
            XCTAssertEqual(AvatarPalette.hex(from: AvatarPalette.color(from: preset)), preset)
        }
        // The picker's grid can return grayscale, wide-gamut and translucent colors.
        XCTAssertEqual(AvatarPalette.hex(from: Color(UIColor(white: 1, alpha: 1))), "#FFFFFF")
        XCTAssertEqual(AvatarPalette.hex(from: Color(.displayP3, red: 1, green: 0, blue: 0)), "#FF0000")
        XCTAssertEqual(AvatarPalette.hex(from: Color(red: 0, green: 0, blue: 1, opacity: 0.5)), "#0000FF")
    }

    func testTextStaysReadableOnAnyProfileColor() throws {
        XCTAssertEqual(ProfileBubbleColors(hex: "#FFFFFF")?.foreground, .black)
        XCTAssertEqual(ProfileBubbleColors(hex: "#FFFF00")?.foreground, .black)
        XCTAssertEqual(ProfileBubbleColors(hex: "#000000")?.foreground, .white)
        XCTAssertEqual(ProfileBubbleColors(hex: "#00007F")?.foreground, .white)
        for red in stride(from: 0, through: 255, by: 51) {
            for green in stride(from: 0, through: 255, by: 51) {
                for blue in stride(from: 0, through: 255, by: 51) {
                    let hex = String(format: "#%02X%02X%02X", red, green, blue)
                    let rgb = try XCTUnwrap(ProfileBubbleColors.rgb(hex))
                    let white = ProfileBubbleColors.contrastWithWhite(rgb)
                    let black = 21 / white
                    XCTAssertGreaterThanOrEqual(ProfileBubbleColors.prefersDarkText(rgb) ? black : white, 4.5, hex)
                    XCTAssertGreaterThanOrEqual(AvatarPalette.initialsColor(on: hex) == .white ? white : black, 3, hex)
                }
            }
        }
    }

    func testPresetsKeepWhiteInitials() {
        for preset in AvatarPalette.colors {
            XCTAssertEqual(AvatarPalette.initialsColor(on: preset), .white, preset)
        }
        XCTAssertEqual(AvatarPalette.initialsColor(on: "#FFFFFF"), .black)
    }
}

final class ChatAccessTests: XCTestCase {
    private let denied = NSError(
        domain: FirestoreErrorDomain,
        code: FirestoreErrorCode.permissionDenied.rawValue,
        userInfo: [NSLocalizedDescriptionKey: "Missing or insufficient permissions."]
    )
    private let offline = NSError(
        domain: FirestoreErrorDomain,
        code: FirestoreErrorCode.unavailable.rawValue,
        userInfo: [NSLocalizedDescriptionKey: "The service is unavailable."]
    )

    private func group(_ memberIds: [String]) -> Chat {
        Chat(
            id: "g",
            memberIds: memberIds,
            memberPhones: [:],
            isGroup: true,
            createdBy: "bob",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )
    }

    func testMemberHasAccessEvenFromCache() {
        let chat = group(["alice", "bob"])
        for cached in [true, false] {
            XCTAssertEqual(ChatAccess.resolve(chat: chat, uid: "alice", isFromCache: cached, error: nil), .available(chat))
        }
    }

    func testAccessIsLostWhenServerSaysSo() {
        XCTAssertEqual(ChatAccess.resolve(chat: nil, uid: "alice", isFromCache: true, error: denied), .lost)
        XCTAssertEqual(ChatAccess.resolve(chat: group(["bob"]), uid: "alice", isFromCache: false, error: nil), .lost)
    }

    func testOfflineAndOldLocalCopiesAreNotLostAccess() {
        XCTAssertEqual(ChatAccess.resolve(chat: nil, uid: "alice", isFromCache: true, error: nil), .unknown)
        XCTAssertEqual(ChatAccess.resolve(chat: nil, uid: "alice", isFromCache: true, error: offline), .unknown)
        XCTAssertEqual(ChatAccess.resolve(chat: group(["bob"]), uid: "alice", isFromCache: true, error: nil), .unknown)
    }

    func testSendErrorHidesRawPermissionText() {
        XCTAssertEqual(
            ChatAccess.sendErrorText(denied, what: "that message"),
            "Couldn't send that message. You may no longer be in this chat."
        )
        XCTAssertEqual(
            ChatAccess.sendErrorText(offline, what: "that GIF"),
            "Couldn't send that GIF. The service is unavailable."
        )
    }
}
