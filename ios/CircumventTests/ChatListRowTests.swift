import SwiftUI
import XCTest
@testable import Circumvent

final class ChatListRowTests: XCTestCase {
    private func group(
        _ memberIds: [String],
        createdBy: String = "me",
        text: String? = "Hi",
        sender: String? = nil,
        phones: [String: String] = [:],
        isGroup: Bool = true
    ) -> Chat {
        Chat(
            id: "g", memberIds: memberIds, memberPhones: phones, isGroup: isGroup, title: "❤️ Family ❤️",
            createdBy: createdBy, createdAt: Date(), updatedAt: Date(),
            lastMessageText: text, lastMessageSenderId: sender
        )
    }

    private func profiles(_ names: [String: String]) -> [String: PublicProfile] {
        names.reduce(into: [:]) { result, entry in
            result[entry.key] = PublicProfile(
                uid: entry.key, displayName: entry.value, avatarColor: "#2E6150", updatedAt: Date()
            )
        }
    }

    func testClusterShowsOtherMembersCreatorFirst() {
        let cluster = ChatListRowLogic.cluster(for: group(["a", "me", "z"], createdBy: "z"), currentUid: "me")
        XCTAssertEqual(cluster, .init(memberIds: ["z", "a"], overflow: 0))
    }

    func testClusterOverflowNeverExceedsFourCircles() {
        let four = ChatListRowLogic.cluster(for: group(["a", "b", "c", "d", "me"]), currentUid: "me")
        XCTAssertEqual(four, .init(memberIds: ["a", "b", "c", "d"], overflow: 0))
        let five = ChatListRowLogic.cluster(for: group(["a", "b", "c", "d", "e", "me"]), currentUid: "me")
        XCTAssertEqual(five, .init(memberIds: ["a", "b", "c"], overflow: 2))
    }

    func testClusterForSomeoneAloneShowsThemselves() {
        XCTAssertEqual(
            ChatListRowLogic.cluster(for: group(["me"]), currentUid: "me"),
            .init(memberIds: ["me"], overflow: 0)
        )
    }

    func testSenderLabelUsesFirstNameUnlessShared() {
        let chat = group(["a", "b", "me"], text: "Voice message", sender: "a")
        XCTAssertEqual(ChatListRowLogic.senderLabel(
            for: chat, currentUid: "me", profiles: profiles(["a": "Brenda Smith", "b": "Logan"])
        ), "Brenda")
        XCTAssertEqual(ChatListRowLogic.senderLabel(
            for: chat, currentUid: "me", profiles: profiles(["a": "Brenda Smith", "b": "brenda Jones"])
        ), "Brenda Smith")
    }

    func testSenderLabelForSelfAndUnknownNames() {
        let phones = ["a": "+15550100123"]
        XCTAssertEqual(ChatListRowLogic.senderLabel(
            for: group(["a", "me"], sender: "me"), currentUid: "me", profiles: [:]
        ), "You")
        XCTAssertEqual(ChatListRowLogic.senderLabel(
            for: group(["a", "me"], sender: "a", phones: phones), currentUid: "me", profiles: profiles(["a": " "])
        ), "(555) 010-0123")
        XCTAssertNil(ChatListRowLogic.senderLabel(
            for: group(["a", "me"], sender: "gone"), currentUid: "me", profiles: [:]
        ))
    }

    func testNoSenderLabelForDirectEmptyOrDeleted() {
        let names = profiles(["a": "Brenda"])
        for chat in [
            group(["a", "me"], sender: "a", isGroup: false),
            group(["a", "me"], text: nil, sender: "a"),
            group(["a", "me"], text: "Message deleted", sender: "a"),
            group(["a", "me"], text: "Message deleted by Brenda", sender: "a")
        ] {
            XCTAssertNil(ChatListRowLogic.senderLabel(for: chat, currentUid: "me", profiles: names))
        }
    }

    func testClusterDescription() {
        let chat = group(["a", "b", "me"])
        XCTAssertEqual(ChatListRowLogic.clusterDescription(
            for: chat, currentUid: "me", profiles: profiles(["a": "Brenda", "b": "Logan"])
        ), "Group with Brenda, Logan")
        XCTAssertEqual(
            ChatListRowLogic.clusterDescription(for: chat, currentUid: "me", profiles: [:]), "Group chat"
        )
    }

    func testPaletteColorsAreReadableAsTextInLightAndDark() throws {
        for hex in AvatarPalette.colors + ["#000000", "#FFFFFF", "#FFFF00"] {
            let rgb = try XCTUnwrap(ProfileBubbleColors.rgb(hex))
            for onDark in [true, false] {
                let adjusted = ReadableTextColor.adjusted(rgb, onDark: onDark)
                XCTAssertGreaterThanOrEqual(
                    ReadableTextColor.contrast(adjusted, onDark: onDark), 4.5, "\(hex) onDark: \(onDark)"
                )
            }
        }
    }
}

/// Issue #51: at large text sizes the time must not squeeze the name.
@MainActor
final class ChatRowLargeTextTests: XCTestCase {
    private func row(_ title: String, size: DynamicTypeSize) -> some View {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let chat = Chat(
            id: "g", memberIds: ["a", "b"], isGroup: true, title: title, createdBy: "a",
            createdAt: yesterday, updatedAt: yesterday, lastMessageText: "Hi", lastMessageAt: yesterday,
            mutedBy: ["": true]
        )
        return ChatRowView(chat: chat)
            .environment(AppSession(auth: AuthSession()))
            .environment(\.dynamicTypeSize, size)
    }

    /// Row height at the width a row has on an iPhone 17 (402 points minus margins and chevron).
    private func height(_ title: String, size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: row(title, size: size))
            .sizeThatFits(in: CGSize(width: 328, height: 2000)).height
    }

    func testNameKeepsTheFullWidthAtLargeSizes() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            // "Garden" fits on one line next to the avatar, so its row is no taller than a one-letter name's.
            XCTAssertEqual(height("Garden", size: size), height("G", size: size), accuracy: 1, "\(size)")
        }
    }

    func testTimeGetsItsOwnLineOnlyAtLargeSizes() {
        // Moving the time to its own line adds far more height than one text size step does.
        let step = height("G", size: .xxxLarge) - height("G", size: .xxLarge)
        let jump = height("G", size: .accessibility1) - height("G", size: .xxxLarge)
        XCTAssertGreaterThan(jump, step + 20)
    }
}
