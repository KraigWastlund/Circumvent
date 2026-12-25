import SwiftUI
import XCTest
@testable import Circumvent

final class ProfileAccentTests: XCTestCase {
    func testAccentIsReadableForAnyProfileColor() throws {
        for red in stride(from: 0, through: 255, by: 51) {
            for green in stride(from: 0, through: 255, by: 51) {
                for blue in stride(from: 0, through: 255, by: 51) {
                    let hex = String(format: "#%02X%02X%02X", red, green, blue)
                    let color = try XCTUnwrap(ProfileBubbleColors.rgb(hex))
                    for dark in [false, true] {
                        for background in [
                            ProfileAccent.threadBackground(dark: dark),
                            ProfileAccent.noteBackground(tint: color, dark: dark),
                        ] {
                            let accent = ProfileAccent.readable(color, on: background, dark: dark)
                            XCTAssertGreaterThanOrEqual(
                                ProfileAccent.contrast(accent, background), ProfileAccent.minContrast, "\(hex) dark: \(dark)"
                            )
                        }
                    }
                }
            }
        }
    }

    func testAccentKeepsColorsThatAlreadyRead() throws {
        let blue = try XCTUnwrap(ProfileBubbleColors.rgb("#2F5D8C"))
        let accent = ProfileAccent.readable(blue, on: ProfileAccent.threadBackground(dark: false), dark: false)
        XCTAssertTrue(accent == blue)
    }

    func testPresetAccentsStayDistinct() throws {
        for dark in [false, true] {
            let accents = try AvatarPalette.colors.map { hex in
                let color = try XCTUnwrap(ProfileBubbleColors.rgb(hex))
                let accent = ProfileAccent.readable(color, on: ProfileAccent.threadBackground(dark: dark), dark: dark)
                return "\(accent)"
            }
            XCTAssertEqual(Set(accents).count, AvatarPalette.colors.count)
        }
    }
}

final class SenderColorTests: XCTestCase {
    private let custom = "#12AB9F"

    private func ownProfile(color: String) throws -> UserProfile {
        try XCTUnwrap(FirestoreMapper.userProfile(id: "kraig", data: [
            "uid": "kraig", "phoneNumber": "+18015550100", "displayName": "Kraig",
            "avatarColor": color, "createdAt": Date(), "updatedAt": Date(),
        ]))
    }

    private func card(_ uid: String, color: String) throws -> PublicProfile {
        try XCTUnwrap(FirestoreMapper.publicProfile(id: uid, data: [
            "uid": uid, "displayName": uid, "avatarColor": color, "updatedAt": Date(),
        ]))
    }

    func testOwnMessagesUseTheColorPickedInSettings() throws {
        let own = try ownProfile(color: custom)
        // Before the public card loads, and while it still has the old color.
        for cards in [[:], ["kraig": try card("kraig", color: "#2E6150")]] {
            let color = PublicProfile.shown(for: "kraig", own: own, publicProfiles: cards)?.avatarColor
            XCTAssertEqual(color, custom)
            XCTAssertEqual(ProfileBubbleColors(hex: color), ProfileBubbleColors(hex: custom))
            XCTAssertNotNil(ProfileBubbleColors(hex: color))
        }
    }

    func testOtherPeoplesMessagesUseTheirOwnColor() throws {
        let own = try ownProfile(color: "#2E6150")
        let cards = ["brenda": try card("brenda", color: custom)]
        XCTAssertEqual(PublicProfile.shown(for: "brenda", own: own, publicProfiles: cards)?.avatarColor, custom)
        XCTAssertNil(PublicProfile.shown(for: "logan", own: own, publicProfiles: cards))
    }

    func testClosingSettingsSavesOnlyWhatChanged() throws {
        let saved = try ownProfile(color: "#2E6150")
        func unsaved(_ name: String, _ color: String) -> ProfileEdit? {
            ProfileEdit(displayName: name, avatarColor: color).unsaved(comparedTo: saved)
        }
        XCTAssertNil(unsaved(" Kraig ", "#2e6150"))
        XCTAssertEqual(unsaved("Kraig", custom), ProfileEdit(displayName: "Kraig", avatarColor: custom))
        XCTAssertEqual(unsaved("Kraig W", "#2E6150")?.displayName, "Kraig W")
        // A name that can't be saved doesn't hold back the color.
        XCTAssertEqual(unsaved("  ", custom), ProfileEdit(displayName: "Kraig", avatarColor: custom))
        XCTAssertNil(unsaved("", "#2E6150"))
    }

    // MARK: Font color

    func testFontColorIsReadFromBothProfileDocuments() throws {
        let data: [String: Any] = [
            "uid": "kraig", "phoneNumber": "+18015550100", "displayName": "Kraig",
            "avatarColor": custom, "bubbleTextColor": "#FFE066", "createdAt": Date(), "updatedAt": Date(),
        ]
        let own = try XCTUnwrap(FirestoreMapper.userProfile(id: "kraig", data: data))
        XCTAssertEqual(own.bubbleTextColor, "#FFE066")
        XCTAssertEqual(PublicProfile.shown(for: "kraig", own: own, publicProfiles: [:])?.bubbleTextColor, "#FFE066")
        XCTAssertEqual(FirestoreMapper.publicProfile(id: "kraig", data: data)?.bubbleTextColor, "#FFE066")
        XCTAssertNil(try ownProfile(color: custom).bubbleTextColor)
        XCTAssertNil(try card("brenda", color: custom).bubbleTextColor)
    }

    func testClosingSettingsSavesTheFontColor() throws {
        var saved = try ownProfile(color: custom)
        func unsaved(_ text: String?) -> ProfileEdit? {
            ProfileEdit(displayName: "Kraig", avatarColor: custom, bubbleTextColor: text).unsaved(comparedTo: saved)
        }
        XCTAssertNil(unsaved(nil))
        XCTAssertEqual(unsaved("#FFE066")?.bubbleTextColor, "#FFE066")
        saved.bubbleTextColor = "#FFE066"
        XCTAssertNil(unsaved("#ffe066"))
        // Back to Auto is a change too.
        let auto = try XCTUnwrap(unsaved(nil))
        XCTAssertNil(auto.bubbleTextColor)
    }

    func testBubblesUseThePickedFontColor() throws {
        let yellow = try XCTUnwrap(Color(hex: "#FFE066"))
        XCTAssertEqual(ProfileBubbleColors(hex: "#2E6150", textHex: "#FFE066")?.foreground, yellow)
        XCTAssertEqual(ThreadGlass.bubble(hex: "#2E6150", textHex: "#FFE066")?.text, yellow)
        for hex in AvatarPalette.colors + ["#FFFFFF"] {
            for auto in [nil, "yellow"] {
                XCTAssertEqual(ProfileBubbleColors(hex: hex, textHex: auto), ProfileBubbleColors(hex: hex))
                XCTAssertEqual(ThreadGlass.bubble(hex: hex, textHex: auto)?.text, ThreadGlass.bubble(hex: hex)?.text)
            }
        }
        XCTAssertNil(ProfileBubbleColors(hex: nil, textHex: "#FFE066"))
    }

    func testHardToReadFontColorsGetAHint() {
        XCTAssertTrue(ProfileBubbleColors.isHardToRead(textHex: "#2E6150", on: "#2E6150"))
        XCTAssertTrue(ProfileBubbleColors.isHardToRead(textHex: "#000000", on: "#1B2A4A"))
        XCTAssertFalse(ProfileBubbleColors.isHardToRead(textHex: "#FFE066", on: "#2E6150"))
        for hex in AvatarPalette.colors {
            XCTAssertFalse(ProfileBubbleColors.isHardToRead(textHex: nil, on: hex))
            XCTAssertFalse(ProfileBubbleColors.isHardToRead(textHex: "#FFFFFF", on: hex))
        }
    }

    func testBarsKeepThePickedColor() throws {
        for hex in AvatarPalette.colors + ["#FF0000", "#FF9500", custom] {
            let color = try XCTUnwrap(ProfileBubbleColors.rgb(hex))
            for dark in [false, true] {
                XCTAssertTrue(ProfileAccent.readable(
                    color, on: ProfileAccent.threadBackground(dark: dark), dark: dark,
                    minContrast: ProfileAccent.minEdgeContrast
                ) == color, hex)
            }
        }
    }
}

final class MappingAndSessionTests: XCTestCase {
    func testChatMappingKeepsM2Fields() {
        let created = Date(timeIntervalSince1970: 10)
        let updated = Date(timeIntervalSince1970: 20)
        let chat = FirestoreMapper.chat(id: "alice_bob", data: [
            "memberIds": ["alice", "bob"],
            "memberPhones": ["alice": "+15550100100", "bob": "+15550100101"],
            "isGroup": false,
            "dmKey": "alice_bob",
            "createdBy": "alice",
            "createdAt": created,
            "updatedAt": updated,
            "lastMessageText": "Hi",
            "lastMessageSenderId": "bob",
            "lastMessageAt": updated,
            "typingAt": ["bob": updated],
            "lastReadAt": ["alice": updated],
            "mutedBy": ["alice": true]
        ])

        XCTAssertEqual(chat?.id, "alice_bob")
        XCTAssertEqual(chat?.lastMessageSenderId, "bob")
        XCTAssertEqual(chat?.typingUserIds, ["bob"])
        XCTAssertEqual(chat?.lastReadAt["alice"], updated)
        XCTAssertEqual(chat?.mutedBy["alice"], true)
        // Older chats still have numbers stored; none may reach the app's screens.
        XCTAssertFalse(String(describing: chat).contains("+1555"))
    }

    func testGroupInviteMapping() {
        let data: [String: Any] = [
            "chatId": "g1", "uid": "bob", "invitedBy": "alice", "inviterName": "Alice",
            "title": "Family", "createdAt": Date(timeIntervalSince1970: 10)
        ]
        let invite = FirestoreMapper.groupInvite(data: data)
        XCTAssertEqual(invite?.chatId, "g1")
        XCTAssertEqual(invite?.message, "Alice invited you to “Family”")

        var bare = data
        bare["inviterName"] = nil
        bare["title"] = nil
        bare["createdAt"] = Date(timeIntervalSince1970: 20)
        bare["chatId"] = "g2"
        let unnamed = FirestoreMapper.groupInvite(data: bare)
        XCTAssertEqual(unnamed?.message, "Someone invited you to a group")
        XCTAssertEqual(GroupInvite.newestFirst([invite, unnamed].compactMap { $0 }).map(\.chatId), ["g2", "g1"])

        bare["chatId"] = nil
        XCTAssertNil(FirestoreMapper.groupInvite(data: bare))
    }

    func testMessageAndProfileMapping() {
        let created = Date(timeIntervalSince1970: 30)
        let message = FirestoreMapper.message(id: "m1", chatId: "c1", data: [
            "senderId": "alice",
            "type": "text",
            "text": "Hello",
            "createdAt": created,
            "reactions": ["bob": "heart"],
            "readBy": ["bob": created]
        ])
        XCTAssertEqual(message?.text, "Hello")
        XCTAssertEqual(message?.tapbacks["bob"], .heart)
        XCTAssertEqual(message?.readReceipts.first?.userId, "bob")

        let profile = FirestoreMapper.userProfile(id: "alice", data: [
            "uid": "alice",
            "phoneNumber": "+15550100100",
            "displayName": "Alice",
            "avatarColor": "#2E6150",
            "fcmTokens": ["ios": "token-1"],
            "createdAt": created,
            "updatedAt": created
        ])
        XCTAssertEqual(profile?.displayName, "Alice")
        XCTAssertEqual(profile?.fcmTokens["ios"], "token-1")
        XCTAssertEqual(profile?.initials, "A")

        let lookup = FirestoreMapper.phoneLookup(e164: "+15550100100", data: [
            "uid": "alice",
            "displayName": "Alice"
        ])
        XCTAssertEqual(lookup?.uid, "alice")
    }

    func testRelativeTimestamps() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(RelativeTimestamp.string(from: now.addingTimeInterval(-10), now: now), "Just now")
        XCTAssertEqual(RelativeTimestamp.string(from: now.addingTimeInterval(-120), now: now), "2m")
    }

    func testIncompleteDocumentsAreRejected() {
        XCTAssertNil(FirestoreMapper.chat(id: "x", data: ["memberIds": ["a"]]))
        XCTAssertNil(FirestoreMapper.message(id: "m", chatId: "c", data: ["senderId": "a"]))
        XCTAssertNil(FirestoreMapper.userProfile(id: "a", data: ["displayName": "A"]))
        XCTAssertNil(FirestoreMapper.phoneLookup(e164: "+15550100100", data: ["uid": "a"]))
    }

    private func chatData(threadStyle: Any?) -> [String: Any] {
        var data: [String: Any] = [
            "memberIds": ["alice", "bob"],
            "memberPhones": ["alice": "+15550100100", "bob": "+15550100101"],
            "isGroup": false,
            "dmKey": "alice_bob",
            "createdBy": "alice",
            "createdAt": Date(timeIntervalSince1970: 10),
            "updatedAt": Date(timeIntervalSince1970: 20)
        ]
        data["threadStyle"] = threadStyle
        return data
    }

    func testChatMappingReadsSharedThreadStyle() {
        // Wire values must match firestore.rules.
        XCTAssertEqual(ThreadStyle.allCases.map(\.rawValue), ["bubbles", "leftAligned", "compact", "notes", "stickyNote"])
        for style in ThreadStyle.allCases {
            let chat = FirestoreMapper.chat(id: "alice_bob", data: chatData(threadStyle: style.rawValue))
            XCTAssertEqual(chat?.threadStyle, style)
        }
    }

    func testMissingOrUnknownThreadStyleStillMapsTheChat() {
        for value in [nil, "sparkles", 7] as [Any?] {
            let chat = FirestoreMapper.chat(id: "alice_bob", data: chatData(threadStyle: value))
            XCTAssertNotNil(chat)
            XCTAssertNil(chat?.threadStyle)
        }
    }

    func testThreadStylePrecedence() {
        XCTAssertEqual(ThreadStyle.resolved(shared: nil, local: nil), .bubbles)
        XCTAssertEqual(ThreadStyle.resolved(shared: nil, local: .compact), .compact)
        XCTAssertEqual(ThreadStyle.resolved(shared: .notes, local: .compact), .notes)
        // A shared Bubbles is a real choice and also beats the local style.
        XCTAssertEqual(ThreadStyle.resolved(shared: .bubbles, local: .compact), .bubbles)
    }

    func testLocalThreadStyleSavedByBuild5IsStillRead() throws {
        let suite = "ThreadStyleTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("notes", forKey: "threadStyle.alice.alice_bob")

        XCTAssertEqual(ThreadStyleStore.load(chatId: "alice_bob", uid: "alice", defaults: defaults), .notes)
        XCTAssertNil(ThreadStyleStore.load(chatId: "alice_bob", uid: "bob", defaults: defaults))
        XCTAssertNil(ThreadStyleStore.load(chatId: "other", uid: "alice", defaults: defaults))
    }
}

/// "Kraig added Logan" lines written by the onChatMemberAdded Cloud Function.
final class SystemMessageTests: XCTestCase {
    private func text(_ id: String, from sender: String) -> Message {
        Message(id: id, chatId: "g1", senderId: sender, type: .text, text: "Hi",
                createdAt: Date(timeIntervalSince1970: 1_000))
    }

    private func memberAdded(text: String? = "Kraig added Logan", sender: String = "system") -> Message {
        Message(id: "s1", chatId: "g1", senderId: sender, type: .memberAdded, text: text,
                createdAt: Date(timeIntervalSince1970: 1_001))
    }

    func testMapsTheDocumentTheFunctionWrites() throws {
        let message = try XCTUnwrap(FirestoreMapper.message(id: "memberAdded_e1", chatId: "g1", data: [
            "senderId": "system",
            "type": "memberAdded",
            "text": "Kraig added Logan",
            "addedIds": ["logan"],
            "actorId": "kraig",
            "createdAt": Date(timeIntervalSince1970: 1_000)
        ]))
        XCTAssertTrue(message.isSystem)
        XCTAssertFalse(message.isMedia)
        XCTAssertFalse(message.isVoice)
        XCTAssertEqual(MessageHelpers.previewText(for: message), "Kraig added Logan")
    }

    func testMapsListLines() throws {
        var data: [String: Any] = [
            "senderId": "system",
            "type": "listChange",
            "text": "Brenda added Milk to Groceries",
            "listId": "l1",
            "listTitle": "Groceries",
            "actorId": "brenda",
            "createdAt": Date(timeIntervalSince1970: 1_000)
        ]
        let message = try XCTUnwrap(FirestoreMapper.message(id: "listChange_e1", chatId: "g1", data: data))
        XCTAssertTrue(message.isSystem)
        XCTAssertEqual(message.list, SharedListLink(id: "l1", title: "Groceries"))
        XCTAssertEqual(MessageHelpers.previewText(for: message), "Brenda added Milk to Groceries")
        XCTAssertFalse(MessageDeletion.canReact(to: message))
        XCTAssertFalse(MessageReply.canReply(to: message))
        XCTAssertFalse(MessagePins.canPin(message))

        // "Kraig deleted the list Groceries" has nothing to open.
        data["listId"] = nil
        XCTAssertNil(try XCTUnwrap(FirestoreMapper.message(id: "e2", chatId: "g1", data: data)).list)

        // Nobody can make their own message look like one.
        data["listId"] = "l1"
        data["type"] = "text"
        XCTAssertNil(try XCTUnwrap(FirestoreMapper.message(id: "e3", chatId: "g1", data: data)).list)
    }

    func testUnknownTypesAreStillSkipped() {
        // What builds before this one do with memberAdded.
        XCTAssertNil(FirestoreMapper.message(id: "x", chatId: "g1", data: [
            "senderId": "system", "type": "somethingNewer", "createdAt": Date()
        ]))
    }

    func testMissingTextHasAFallback() {
        XCTAssertEqual(MessageHelpers.previewText(for: memberAdded(text: nil)), "Someone was added")
        XCTAssertEqual(MessageHelpers.previewText(for: memberAdded(text: "  ")), "Someone was added")
    }

    func testOffersNoReactionsOrDeletion() {
        XCTAssertFalse(MessageDeletion.canReact(to: memberAdded()))
        XCTAssertFalse(MessageDeletion.canDelete(memberAdded(), currentUid: "kraig"))
        XCTAssertFalse(MessageDeletion.canDelete(memberAdded(sender: "kraig"), currentUid: "kraig"))
    }

    func testDoesNotTakeTheDeliveredStatusFromTheLastRealMessage() {
        let mine = text("m1", from: "kraig")
        XCTAssertEqual(ReadReceiptLogic.latestOutgoing(in: [mine, memberAdded()], currentUid: "kraig")?.id, "m1")
    }

    func testDeletingTheLastRealMessageStillUpdatesTheChatPreview() {
        let first = text("m1", from: "kraig")
        let last = text("m2", from: "kraig")
        let messages = [first, last, memberAdded()]
        XCTAssertEqual(
            MessageDeletion.chatPreviewAfterDeleting(last, messages: messages, deleterName: "Kraig"),
            "Message deleted by Kraig"
        )
        XCTAssertNil(MessageDeletion.chatPreviewAfterDeleting(first, messages: messages, deleterName: "Kraig"))
    }

    func testNextMessageStartsANewRunAfterASystemLine() {
        let starts = ThreadGrouping.runStartIds([text("m1", from: "kraig"), memberAdded(), text("m2", from: "kraig")])
        XCTAssertTrue(starts.contains("m2"))
    }

    func testSenderChangesAreOnlyBetweenDifferentPeople() {
        let messages = [
            text("m1", from: "kraig"), text("m2", from: "kraig"),
            text("m3", from: "brenda"), text("m4", from: "brenda"), text("m5", from: "kraig")
        ]
        XCTAssertEqual(ThreadGrouping.senderChangeIds(messages), ["m3", "m5"])
        XCTAssertEqual(ThreadGrouping.senderChangeIds([]), [])
    }

    func testSystemLinesAddNoSenderChangeSpace() {
        let messages = [text("m1", from: "brenda"), memberAdded(), text("m2", from: "brenda")]
        XCTAssertEqual(ThreadGrouping.senderChangeIds(messages), [])
    }

    func testPendingMediaChangesSenderOnlyAfterSomeoneElse() {
        XCTAssertTrue(ThreadGrouping.changesSender(from: text("m1", from: "brenda"), to: "kraig"))
        XCTAssertFalse(ThreadGrouping.changesSender(from: text("m1", from: "kraig"), to: "kraig"))
        XCTAssertFalse(ThreadGrouping.changesSender(from: nil, to: "kraig"))
    }

    func testEveryStyleSpacesDifferentPeopleFurtherApart() {
        for style in ThreadStyle.allCases {
            XCTAssertGreaterThan(style.senderChangeSpacing, 0, style.rawValue)
        }
    }
}

final class DayDividerTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func title(_ date: Date, now: Date) -> String {
        RelativeTimestamp.dayTitle(for: date, now: now, calendar: calendar, locale: locale)
    }

    func testTitles() {
        let now = date(2026, 12, 23, 9)
        XCTAssertEqual(title(date(2026, 12, 23, 0), now: now), "Today")
        XCTAssertEqual(title(date(2026, 12, 22, 23, 59), now: now), "Yesterday")
        XCTAssertEqual(title(date(2026, 12, 21, 3, 25), now: now), "Mon, Dec 21")
        XCTAssertEqual(title(date(2025, 12, 21, 12), now: now), "Sun, Dec 21, 2025")
    }

    func testTodayTurnsIntoYesterdayAtMidnight() {
        let sent = date(2026, 12, 31, 23, 58)
        XCTAssertEqual(title(sent, now: date(2026, 12, 31, 23, 59)), "Today")
        XCTAssertEqual(title(sent, now: date(2027, 1, 1, 0)), "Yesterday")
    }

    private func stamp(_ date: Date, now: Date) -> String {
        RelativeTimestamp.messageStamp(for: date, now: now, calendar: calendar, locale: locale)
            // The system puts a narrow no-break space before AM and PM.
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func testMessageStamps() {
        let now = date(2026, 12, 23, 9) // Wednesday
        XCTAssertEqual(stamp(date(2026, 12, 23, 3, 7), now: now), "3:07 AM")
        XCTAssertEqual(stamp(date(2026, 12, 22, 23, 48), now: now), "Yesterday 11:48 PM")
        XCTAssertEqual(stamp(date(2026, 12, 21, 23, 48), now: now), "Monday 11:48 PM")
        // Three days ago, whatever the time of day.
        XCTAssertEqual(stamp(date(2026, 12, 20, 0), now: now), "Sunday 12:00 AM")
        XCTAssertEqual(stamp(date(2026, 12, 19, 23, 59), now: now), "Dec 19 11:59 PM")
        XCTAssertEqual(stamp(date(2025, 12, 18, 23, 48), now: now), "Dec 18, 2025 11:48 PM")
    }

    func testMessageStampNamesTheDayForTheWholeWeek() {
        let saturday = date(2026, 12, 26, 9)
        XCTAssertEqual(stamp(date(2026, 12, 20, 8), now: saturday), "Sunday 8:00 AM")
        XCTAssertEqual(stamp(date(2026, 12, 19, 8), now: saturday), "Dec 19 8:00 AM")
        // Last week, but within three days.
        XCTAssertEqual(stamp(date(2026, 12, 25, 8), now: date(2026, 12, 28, 9)), "Friday 8:00 AM")
    }

    func testMessageStampAroundMidnightAndNewYear() {
        let sent = date(2026, 12, 31, 23, 58)
        XCTAssertEqual(stamp(sent, now: date(2026, 12, 31, 23, 59)), "11:58 PM")
        XCTAssertEqual(stamp(sent, now: date(2027, 1, 1, 0)), "Yesterday 11:58 PM")
        XCTAssertEqual(stamp(date(2027, 1, 1, 0), now: sent), "12:00 AM")
    }

    func testOneLinePerDay() {
        let starts = ThreadDays.startIds([
            ("a", date(2026, 12, 21, 3, 25)),
            ("b", date(2026, 12, 21, 23, 59)),
            ("c", date(2026, 12, 22, 0)),
            ("d", date(2026, 12, 23, 2, 45)),
            ("e", date(2026, 12, 23, 2, 55))
        ], calendar: calendar)
        XCTAssertEqual(starts, ["a", "c", "d"])
        XCTAssertTrue(ThreadDays.startIds([], calendar: calendar).isEmpty)
    }

    func testLinesNeverGoBackInTime() {
        // A photo that failed to send yesterday stays below today's messages.
        let starts = ThreadDays.startIds([
            ("today", date(2026, 12, 23, 8)),
            ("failed", date(2026, 12, 22, 20)),
            ("sending", date(2026, 12, 23, 9))
        ], calendar: calendar)
        XCTAssertEqual(starts, ["today"])
    }
}

final class StickyNoteTests: XCTestCase {
    private let ids = (0..<500).map { "message-\($0)" }

    func testPlacementIsStableAcrossLaunches() {
        // Fixed values: a change here would move every note people already have.
        XCTAssertEqual(StickyNote.stableHash(""), 0xf52a15e9a9b5e89b)
        XCTAssertEqual(StickyNote.stableHash("message-1"), 0x48c2837a944a4b57)
        XCTAssertEqual(StickyNote(id: "message-1"), StickyNote(id: "message-1"))
    }

    func testPlacementVaries() {
        let notes = ids.map(StickyNote.init(id:))
        XCTAssertTrue(notes.contains { $0.position < 0.1 })
        XCTAssertTrue(notes.contains { $0.position > 0.9 })
        XCTAssertTrue(notes.contains { $0.tilt < -4 })
        XCTAssertTrue(notes.contains { $0.tilt > 4 })
        XCTAssertTrue(notes.allSatisfy { (1.5...5).contains(abs($0.tilt)) })
        XCTAssertEqual(Set(ids.map(StickyNote.paper(for:))).count, StickyNote.Paper.allCases.count)
    }

    func testTurnedNotesStayOnScreen() {
        // The thread's width on the narrowest iPhone, a current iPhone and an iPad.
        for container in [296.0, 378, 1000] as [CGFloat] {
            let widest = container - StickyNote.maxSideOverhang * 2
            for size in [
                CGSize(width: 170, height: 128),
                CGSize(width: 264, height: 380),
                CGSize(width: widest, height: 60),
                CGSize(width: widest, height: 4000),
            ] {
                for id in ids {
                    let note = StickyNote(id: id)
                    let radians = abs(note.angle(for: size)) * .pi / 180
                    let turnedWidth = size.width * cos(radians) + size.height * sin(radians)
                    let center = note.originX(noteSize: size, containerWidth: container) + size.width / 2
                    XCTAssertGreaterThanOrEqual(center - turnedWidth / 2, -0.01)
                    XCTAssertLessThanOrEqual(center + turnedWidth / 2, container + 0.01)
                }
            }
        }
    }
}

final class SignInScreenTests: XCTestCase {
    func testLegalLinksPointAtTheLivePages() {
        XCTAssertEqual(AppLinks.termsOfUseURL.absoluteString, "https://ktwappsllc.com/terms/")
        XCTAssertEqual(AppLinks.privacyPolicyURL.absoluteString, "https://ktwappsllc.com/privacy/")
    }

    func testSignInIconIsInTheAssetCatalog() {
        XCTAssertNotNil(UIImage(named: "YakYakIcon"))
    }
}

/// The thread's rows are a few messages each, and very long messages on their own (#170, #175).
final class ThreadSegmentsTests: XCTestCase {
    private let long = String(repeating: "word ", count: 800)

    private func message(_ id: String, _ text: String? = "hi", isDeleted: Bool = false) -> Message {
        Message(
            id: id, chatId: "c", senderId: "a", type: .text, text: text,
            createdAt: Date(timeIntervalSince1970: 0), isDeleted: isDeleted
        )
    }

    private func ids(_ segments: [ThreadSegments.Segment]) -> [[String]] {
        segments.map { $0.messages.map(\.id) }
    }

    private func messages(_ range: ClosedRange<Int>) -> [Message] {
        range.map { message("\($0)") }
    }

    func testAFewMessagesPerSegment() {
        var segments = ThreadSegments()
        XCTAssertEqual(ids(segments.update([message("1"), message("2"), message("3", nil)])), [["1", "2", "3"]])
        XCTAssertEqual(segments.update([]), [])
        XCTAssertEqual(segments.update(messages(1...25)).map(\.messages.count), [10, 10, 5])
    }

    func testLongMessagesAreSetApartInOrder() {
        var segments = ThreadSegments()
        let messages = [message("1"), message("2", long), message("3", long), message("4"), message("5", long)]
        let result = segments.update(messages)
        XCTAssertEqual(ids(result), [["1"], ["2"], ["3"], ["4"], ["5"]])
        XCTAssertEqual(result.map(\.isLong), [false, true, true, false, true])
        XCTAssertEqual(Set(result.map(\.id)).count, 5)
    }

    func testFindsTheSegmentOfAMessage() {
        var segments = ThreadSegments()
        let result = segments.update(messages(1...12))
        XCTAssertEqual(segments.segmentId(of: "10"), result[0].id)
        XCTAssertEqual(segments.segmentId(of: "11"), result[1].id)
        XCTAssertNil(segments.segmentId(of: "13"))
    }

    /// Typing updates the thread without changing its messages.
    func testSegmentsAreTheSameWhenNothingChanged() {
        var segments = ThreadSegments()
        let all = messages(1...14) + [message("15", long)] + messages(16...20)
        let first = segments.update(all)
        XCTAssertEqual(segments.update(all), first)
    }

    func testWhatCountsAsLong() {
        XCTAssertFalse(ThreadSegments.isLong(message("1", String(repeating: "a", count: 1200))))
        XCTAssertTrue(ThreadSegments.isLong(message("1", String(repeating: "a", count: 1201))))
        XCTAssertFalse(ThreadSegments.isLong(message("1", String(repeating: "a\n", count: 29))))
        XCTAssertTrue(ThreadSegments.isLong(message("1", String(repeating: "a\n", count: 30))))
        XCTAssertFalse(ThreadSegments.isLong(message("1", long, isDeleted: true)))
    }

    /// Otherwise rows on screen would be thrown away and built again.
    func testSegmentsStayWhenMessagesAreAdded() {
        var segments = ThreadSegments()
        let start = messages(101...112) + [message("113", long), message("114")]
        let first = segments.update(start)
        XCTAssertEqual(first.map(\.messages.count), [10, 2, 1, 1])

        let sent = segments.update(start + messages(115...125))
        XCTAssertEqual(sent.map(\.messages.count), [10, 2, 1, 10, 2])
        XCTAssertEqual(sent.prefix(4).map(\.id), first.map(\.id))

        let older = segments.update(messages(86...100) + start + messages(115...125))
        XCTAssertEqual(older.map(\.messages.count), [10, 5, 10, 2, 1, 10, 2])
        XCTAssertEqual(Array(older.suffix(5)), sent)
        XCTAssertEqual(Set(older.map(\.id)).count, 7)
    }

    func testAMessageInsideAFullSegmentDoesNotMoveTheOthers() {
        var segments = ThreadSegments()
        let first = segments.update(messages(1...20))
        let inserted = segments.update(messages(1...5) + [message("5b")] + messages(6...20))
        XCTAssertEqual(inserted.map(\.id), first.map(\.id))
        XCTAssertEqual(inserted.map(\.messages.count), [11, 10])
    }

    /// An edit can make a message long, and back.
    func testIdsStayUniqueWhenSegmentsSplitAndJoin() {
        var segments = ThreadSegments()
        let whole = segments.update([message("1"), message("2"), message("3")])
        let split = segments.update([message("1"), message("2", long), message("3")])
        XCTAssertEqual(split.first?.id, whole.first?.id)
        XCTAssertEqual(Set(split.map(\.id)).count, 3)
        let back = segments.update([message("1"), message("2"), message("3")])
        XCTAssertEqual(back.first?.id, whole.first?.id)
        XCTAssertEqual(back.flatMap(\.messages).map(\.id), ["1", "2", "3"])
        XCTAssertEqual(Set(back.map(\.id)).count, back.count)
    }
}
