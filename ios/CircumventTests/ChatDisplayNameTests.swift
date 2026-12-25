import XCTest
@testable import Circumvent

final class ChatDisplayNameTests: XCTestCase {
    private func profile(_ uid: String, _ name: String, chatName: String? = nil) -> PublicProfile {
        PublicProfile(uid: uid, displayName: name, chatDisplayName: chatName, avatarColor: "#000000", updatedAt: .distantPast)
    }

    private func chat(isGroup: Bool = true, names: [String: String] = [:]) -> Chat {
        Chat(
            id: "c", memberIds: ["a", "b"], isGroup: isGroup, createdBy: "a",
            createdAt: .distantPast, updatedAt: .distantPast,
            lastMessageText: "Hi", lastMessageSenderId: "b", memberDisplayNames: names
        )
    }

    func testThisChatWinsOverEveryChatWinsOverProfileName() {
        let brenda = profile("b", "Brenda", chatName: "Mom")
        let named = chat(names: ["b": " Grandma ", "a": "Someone else"])
        XCTAssertEqual(ChatDisplayName.name(for: "b", in: named, profile: brenda), "Grandma")
        XCTAssertEqual(ChatDisplayName.name(for: "b", in: chat(), profile: brenda), "Mom")
        XCTAssertEqual(ChatDisplayName.name(for: "b", in: nil, profile: brenda), "Mom")
        XCTAssertEqual(ChatDisplayName.name(for: "b", in: chat(), profile: profile("b", "Brenda")), "Brenda")
        XCTAssertNil(ChatDisplayName.name(for: "b", in: chat(), profile: nil))

        XCTAssertEqual(ChatDisplayName.source(for: "b", in: named, profile: brenda), .thisChat)
        XCTAssertEqual(ChatDisplayName.source(for: "b", in: chat(), profile: brenda), .everyChat)
        XCTAssertEqual(ChatDisplayName.source(for: "b", in: chat(), profile: profile("b", "Brenda")), .profileName)
    }

    func testBlankNamesFallBack() {
        let brenda = profile("b", "Brenda", chatName: "  ")
        XCTAssertEqual(ChatDisplayName.name(for: "b", in: chat(names: ["b": " \n"]), profile: brenda), "Brenda")
        XCTAssertEqual(ChatDisplayName.source(for: "b", in: chat(names: ["b": ""]), profile: brenda), .profileName)
    }

    func testLimitKeepsWholeCharacters() {
        XCTAssertEqual(ChatDisplayName.limited("Brenda"), "Brenda")
        XCTAssertEqual(ChatDisplayName.limited(String(repeating: "a", count: 41)).count, 40)
        XCTAssertEqual(ChatDisplayName.limited(String(repeating: "a", count: 39) + "🦄"), String(repeating: "a", count: 39))
    }

    func testChatListUsesTheNamesOfTheChat() {
        let profiles = ["a": profile("a", "Kraig"), "b": profile("b", "Brenda", chatName: "Mom")]
        let named = chat(names: ["b": "Grandma"])
        XCTAssertEqual(ChatIdentity.displayTitle(for: chat(isGroup: false), currentUid: "a", profiles: profiles), "Mom")
        XCTAssertEqual(
            ChatIdentity.displayTitle(for: chat(isGroup: false, names: ["b": "Grandma"]), currentUid: "a", profiles: profiles),
            "Grandma"
        )
        XCTAssertEqual(ChatIdentity.memberNamesForDefaultTitle(in: named, profiles: profiles), ["Kraig", "Grandma"])
        XCTAssertEqual(ChatListRowLogic.senderLabel(for: named, currentUid: "a", profiles: profiles), "Grandma")
        XCTAssertEqual(profiles.named(in: named)["b"]?.displayName, "Grandma")
    }

    func testMapping() {
        let now = Date()
        let mapped = FirestoreMapper.chat(id: "c", data: [
            "memberIds": ["a", "b"], "createdBy": "a", "createdAt": now, "updatedAt": now,
            "memberDisplayNames": ["b": "Grandma", "a": 1] as [String: Any]
        ])
        XCTAssertEqual(mapped?.memberDisplayNames, ["b": "Grandma"])
        let card = FirestoreMapper.publicProfile(id: "b", data: ["displayName": "Brenda", "chatDisplayName": "Mom"])
        XCTAssertEqual(card?.displayName, "Brenda")
        XCTAssertEqual(card?.chatDisplayName, "Mom")
        let own = FirestoreMapper.userProfile(id: "b", data: [
            "phoneNumber": "+15550000000", "displayName": "Brenda", "chatDisplayName": "Mom", "createdAt": now, "updatedAt": now
        ])
        XCTAssertEqual(own.map { PublicProfile($0).chatDisplayName }, "Mom")
    }

    func testSettingsSavesAndClearsTheDisplayName() {
        func saved(_ chatName: String?) -> UserProfile {
            UserProfile(
                uid: "b", phoneNumber: "+15550000000", displayName: "Brenda", chatDisplayName: chatName,
                avatarColor: "#000000", createdAt: .distantPast, updatedAt: .distantPast
            )
        }
        func edit(_ chatName: String) -> ProfileEdit {
            ProfileEdit(displayName: "Brenda", chatDisplayName: chatName, avatarColor: "#000000")
        }
        XCTAssertNil(edit(" ").unsaved(comparedTo: saved(nil)))
        XCTAssertNil(edit("Mom ").unsaved(comparedTo: saved("Mom")))
        XCTAssertEqual(edit(" Mom").unsaved(comparedTo: saved(nil))?.chatDisplayName, "Mom")
        let cleared = edit("").unsaved(comparedTo: saved("Mom"))
        XCTAssertNotNil(cleared)
        XCTAssertNil(cleared?.chatDisplayName)
    }
}
