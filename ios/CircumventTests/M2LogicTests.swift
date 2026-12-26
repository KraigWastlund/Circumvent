import SwiftUI
import XCTest
@testable import Circumvent

final class M2LogicTests: XCTestCase {
    func testTypingExpiryAndCopy() {
        let now = Date(timeIntervalSince1970: 100)
        let typingAt = [
            "brenda": now.addingTimeInterval(-2),
            "logan": now.addingTimeInterval(-9),
            "me": now
        ]
        XCTAssertEqual(
            TypingPresence.activeTypistIds(typingAt: typingAt, excluding: "me", now: now),
            ["brenda"]
        )
        XCTAssertEqual(TypingPresence.indicatorText(names: ["Brenda"]), "Brenda is typing…")
        XCTAssertEqual(TypingPresence.indicatorText(names: ["Brenda", "Logan"]), "2 people are typing…")
        XCTAssertTrue(TypingPresence.shouldPublish(lastPublishedAt: nil, now: now))
        XCTAssertFalse(TypingPresence.shouldPublish(lastPublishedAt: now.addingTimeInterval(-1), now: now))
        XCTAssertFalse(TypingPresence.shouldPublish(lastPublishedAt: now.addingTimeInterval(-4.9), now: now))
        XCTAssertTrue(TypingPresence.shouldPublish(lastPublishedAt: now.addingTimeInterval(-5), now: now))
    }

    func testOpenChatOnlyUpdatesWhenTypingRunsOutOrTheDayChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12)))
        func showsChange(after seconds: TimeInterval, typingAt: [String: Date] = [:]) -> Bool {
            TypingPresence.showsChange(
                from: noon,
                to: noon.addingTimeInterval(seconds),
                typingAt: typingAt,
                excluding: "me",
                calendar: calendar
            )
        }
        XCTAssertFalse(showsChange(after: 1))
        XCTAssertFalse(showsChange(after: 3600))
        XCTAssertTrue(showsChange(after: 12 * 3600))

        XCTAssertFalse(showsChange(after: 8, typingAt: ["brenda": noon]))
        XCTAssertTrue(showsChange(after: 9, typingAt: ["brenda": noon]))
        XCTAssertFalse(showsChange(after: 9, typingAt: ["me": noon]))
        // Already over before, so nothing was shown.
        XCTAssertFalse(showsChange(after: 9, typingAt: ["brenda": noon.addingTimeInterval(-10)]))
        // Started after the thread last updated.
        XCTAssertFalse(showsChange(after: 101, typingAt: ["brenda": noon.addingTimeInterval(100)]))
        XCTAssertTrue(showsChange(after: 109, typingAt: ["brenda": noon.addingTimeInterval(100)]))
    }

    func testUnreadAndReadReceiptCopy() {
        let lastAt = Date(timeIntervalSince1970: 50)
        var chat = Chat(
            id: "alice_bob",
            memberIds: ["alice", "bob"],
            createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: lastAt,
            lastMessageText: "Hi",
            lastMessageSenderId: "bob",
            lastMessageAt: lastAt
        )
        XCTAssertTrue(ReadReceiptLogic.isUnread(chat: chat, currentUid: "alice"))
        chat.lastReadAt["alice"] = lastAt
        XCTAssertFalse(ReadReceiptLogic.isUnread(chat: chat, currentUid: "alice"))
        XCTAssertFalse(ReadReceiptLogic.isUnread(chat: chat, currentUid: "bob"))

        let outgoing = Message(
            id: "m1",
            chatId: chat.id,
            senderId: "alice",
            type: .text,
            text: "Hello",
            createdAt: Date(timeIntervalSince1970: 40)
        )
        chat.lastMessageSenderId = "alice"
        chat.lastReadAt["bob"] = Date(timeIntervalSince1970: 41)
        XCTAssertEqual(
            ReadReceiptLogic.statusText(
                for: outgoing,
                messages: [outgoing],
                chat: chat,
                currentUid: "alice",
                names: ["bob": "Bob"]
            ),
            "Read"
        )

        chat.isGroup = true
        chat.memberIds = ["alice", "bob", "cara"]
        chat.lastReadAt["cara"] = Date(timeIntervalSince1970: 42)
        XCTAssertEqual(
            ReadReceiptLogic.statusText(
                for: outgoing,
                messages: [outgoing],
                chat: chat,
                currentUid: "alice",
                names: ["bob": "Brenda", "cara": "Logan"]
            ),
            "Read by Brenda, Logan"
        )
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: [chat], currentUid: "cara"), 1)
    }

    func testVoiceMessagesAreSeenAndPlayedButNeverRead() {
        let voice = Message(id: "v1", chatId: "c", senderId: "alice", type: .audio, mediaPath: "v1.m4a",
                            createdAt: Date(timeIntervalSince1970: 40))
        let single = Chat(id: "c", memberIds: ["alice", "bob"], createdBy: "alice",
                          createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 40))
        var group = single
        group.isGroup = true
        group.memberIds = ["alice", "bob", "cara"]
        let names = ["bob": "Brenda", "cara": "Belle", "gone": "Gone"]
        func text(_ chat: Chat, _ message: Message, readBy: [String] = [], names: [String: String] = names) -> String? {
            var chat = chat
            for uid in readBy { chat.lastReadAt[uid] = Date(timeIntervalSince1970: 50) }
            return ReadReceiptLogic.statusText(for: message, messages: [message], chat: chat, currentUid: "alice", names: names)
        }
        func played(_ uids: String...) -> Message {
            var message = voice
            for uid in uids { message.playedAt[uid] = Date(timeIntervalSince1970: 60) }
            return message
        }

        XCTAssertEqual(text(single, voice), "Delivered")
        XCTAssertEqual(text(single, voice, readBy: ["bob"]), "Seen")
        XCTAssertEqual(text(single, played("bob"), readBy: ["bob"]), "Played")
        XCTAssertEqual(text(single, played("bob")), "Played", "The read marker isn't here yet")

        let both = ["bob", "cara"]
        XCTAssertEqual(text(group, voice, readBy: both), "Seen by Brenda, Belle")
        XCTAssertEqual(text(group, played("cara"), readBy: both), "Played by Belle")
        XCTAssertEqual(text(group, played("cara", "bob"), readBy: both), "Played by Brenda, Belle")
        XCTAssertEqual(text(group, played("bob"), readBy: both, names: [:]), "Played")
        // Someone who left the group, and the sender, don't count.
        XCTAssertEqual(text(group, played("gone", "alice"), readBy: ["bob"]), "Seen by Brenda")
        var sending = played("bob")
        sending.isSending = true
        XCTAssertEqual(text(group, sending, readBy: both), "Sending…")

        // Photos, videos and GIFs are seen; with words they are read.
        for type in [MessageType.image, .video] {
            var media = voice
            media.type = type
            XCTAssertEqual(text(group, media, readBy: both), "Seen by Brenda, Belle")
            XCTAssertEqual(text(single, media, readBy: ["bob"]), "Seen")
            media.text = "Look"
            XCTAssertEqual(text(group, media, readBy: both), "Read by Brenda, Belle")
        }
        var gif = voice
        gif.type = .text
        gif.text = GifMessage.fallbackText
        XCTAssertEqual(text(single, gif, readBy: ["bob"]), "Read")
        gif.gif = GifAttachment(url: "https://static.klipy.com/a.gif", width: 1, height: 1)
        XCTAssertEqual(text(single, gif, readBy: ["bob"]), "Seen")
    }

    func testPlaysCountAsAChangeOnlyWhereTheyShow() {
        func voice(_ id: String, _ sender: String, _ at: TimeInterval) -> Message {
            Message(id: id, chatId: "c", senderId: sender, type: .audio, createdAt: Date(timeIntervalSince1970: at))
        }
        let before = [voice("old", "alice", 1), voice("latest", "alice", 2), voice("theirs", "bob", 3)]
        let after = before.map { message in
            var message = message
            message.playedAt = ["cara": Date(timeIntervalSince1970: 9)]
            return message
        }
        XCTAssertEqual(ReadReceiptLogic.withVisiblePlays(after, currentUid: "alice"), [before[0], after[1], before[2]])
        XCTAssertEqual(ReadReceiptLogic.withVisiblePlays(before, currentUid: "alice"), before)
    }

    func testAPlayIsReportedOnceUnlessSavingFailed() {
        var reports = VoicePlayReports()
        var voice = Message(id: "v", chatId: "c", senderId: "bob", type: .audio, createdAt: Date())
        XCTAssertFalse(reports.shouldReport(voice, uid: "bob"), "Their own message")
        XCTAssertFalse(reports.shouldReport(voice, uid: ""))
        XCTAssertTrue(reports.shouldReport(voice, uid: "me"))
        XCTAssertFalse(reports.shouldReport(voice, uid: "me"))
        XCTAssertTrue(reports.shouldReport(voice, uid: "cara"), "Someone else on this phone")
        reports.failed(voice, uid: "me")
        XCTAssertTrue(reports.shouldReport(voice, uid: "me"))
        reports.failed(voice, uid: "me")
        voice.playedAt["me"] = Date()
        XCTAssertFalse(reports.shouldReport(voice, uid: "me"), "Played on another phone")
        voice.playedAt = [:]
        voice.type = .text
        XCTAssertFalse(reports.shouldReport(voice, uid: "me"))
    }

    func testMapsWhoPlayedAVoiceMessage() {
        let at = Date(timeIntervalSince1970: 2)
        var data: [String: Any] = ["senderId": "bob", "type": "audio", "createdAt": at, "playedBy": ["me": at]]
        XCTAssertEqual(FirestoreMapper.message(id: "m", chatId: "c", data: data)?.playedAt, ["me": at])
        data["type"] = "text"
        XCTAssertEqual(FirestoreMapper.message(id: "m", chatId: "c", data: data)?.playedAt, [:])
    }

    func testBadgeCountsUnreadUnmutedChats() {
        func chat(_ id: String, readAt: TimeInterval? = nil, mutedBy: [String: Bool] = [:]) -> Chat {
            Chat(
                id: id,
                memberIds: ["alice", "bob"],
                createdBy: "alice",
                createdAt: Date(timeIntervalSince1970: 1),
                updatedAt: Date(timeIntervalSince1970: 50),
                lastMessageSenderId: "bob",
                lastMessageAt: Date(timeIntervalSince1970: 50),
                lastReadAt: readAt.map { ["alice": Date(timeIntervalSince1970: $0)] } ?? [:],
                mutedBy: mutedBy
            )
        }
        let unread = [chat("never"), chat("old", readAt: 40), chat("mutedByBob", mutedBy: ["bob": true])]
        let quiet = [chat("read", readAt: 60), chat("muted", mutedBy: ["alice": true])]
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: unread + quiet, currentUid: "alice"), 3)
        XCTAssertEqual(ReadReceiptLogic.badgeCount(chats: quiet, currentUid: "alice"), 0)

        // On the back button of an open chat, that chat doesn't count.
        func others(_ openChatId: String) -> Int {
            ReadReceiptLogic.otherUnreadCount(chats: unread + quiet, openChatId: openChatId, currentUid: "alice")
        }
        XCTAssertEqual(others("old"), 2)
        XCTAssertEqual(others("read"), 3)
        XCTAssertEqual(others("muted"), 3)
        XCTAssertEqual(ReadReceiptLogic.backButtonLabel(otherUnread: 1), "Back, 1 other chat with unread messages")
        XCTAssertEqual(ReadReceiptLogic.backButtonLabel(otherUnread: 2), "Back, 2 other chats with unread messages")
    }

    func testUnsentMessagesShowSendingUntilTheServerHasThem() {
        let chat = Chat(
            id: "alice_bob",
            memberIds: ["alice", "bob"],
            createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1),
            // Bob is reading right now, even past the unsent messages' estimated times.
            lastReadAt: ["bob": Date(timeIntervalSince1970: 100)]
        )
        func message(_ id: String, at seconds: TimeInterval, from sender: String = "alice", isSending: Bool = false) -> Message {
            Message(id: id, chatId: chat.id, senderId: sender, type: .text, text: "Hi",
                    createdAt: Date(timeIntervalSince1970: seconds), isSending: isSending)
        }
        func statuses(_ messages: [Message], in chat: Chat) -> [String?] {
            messages.map {
                ReadReceiptLogic.statusText(for: $0, messages: messages, chat: chat, currentUid: "alice", names: [:])
            }
        }
        var messages = [message("m1", at: 10), message("m2", at: 20, isSending: true), message("m3", at: 30, isSending: true)]
        XCTAssertEqual(statuses(messages, in: chat), ["Read", "Sending…", "Sending…"])

        var unread = chat
        unread.lastReadAt = [:]
        XCTAssertEqual(statuses(messages, in: unread), ["Delivered", "Sending…", "Sending…"])

        messages[1].isSending = false
        messages[2].isSending = false
        XCTAssertEqual(statuses(messages, in: unread), [nil, nil, "Delivered"])

        messages[2].isSending = true
        messages[2].isDeleted = true
        XCTAssertEqual(statuses(messages, in: unread), [nil, "Delivered", nil])
    }

    func testMessageIsAwaitingServerOnlyWhileItsTimeIsUnset() {
        XCTAssertTrue(FirestoreMapper.isAwaitingServer(rawData: ["createdAt": NSNull()]))
        // Delivered, with an edit still waiting to be sent.
        XCTAssertFalse(FirestoreMapper.isAwaitingServer(rawData: ["createdAt": Date(), "editedAt": NSNull()]))

        let data: [String: Any] = ["senderId": "alice", "type": "text", "text": "Hi", "createdAt": Date()]
        XCTAssertEqual(FirestoreMapper.message(id: "m1", chatId: "c1", data: data)?.isSending, false)
        XCTAssertEqual(FirestoreMapper.message(id: "m1", chatId: "c1", data: data, isSending: true)?.isSending, true)
    }

    // MARK: - Animated reactions

    private func reacted(_ id: String, _ tapbacks: [String: Tapback] = [:], text: String = "Hi", isSending: Bool = false) -> Message {
        Message(id: id, chatId: "c1", senderId: "alice", type: .text, text: text,
                createdAt: Date(timeIntervalSince1970: 10), tapbacks: tapbacks, isSending: isSending)
    }

    func testOnlyNewReactionsAreAnimated() {
        let old = [reacted("m1"), reacted("m2", ["bob": .heart])]
        func animates(_ new: [Message]) -> Bool { TapbackLogic.onlyAddsReactions(old: old, new: new) }

        XCTAssertTrue(animates([reacted("m1", ["bob": .heart]), old[1]]))
        XCTAssertTrue(animates([old[0], reacted("m2", ["bob": .heart, "carol": .laugh])]))
        XCTAssertTrue(animates([old[0], reacted("m2", ["bob": .laugh])]), "Another reaction instead")

        XCTAssertFalse(animates(old), "Nothing changed")
        XCTAssertFalse(animates([old[0], reacted("m2")]), "The last reaction was removed")
        XCTAssertFalse(animates([reacted("m1", ["bob": .heart], text: "Edited"), old[1]]))
        XCTAssertFalse(animates([reacted("m1", ["bob": .heart]), old[1], reacted("m3")]), "A new message too")
        XCTAssertFalse(animates([reacted("m0", ["bob": .heart]), old[1]]), "Another message")
        XCTAssertFalse(TapbackLogic.onlyAddsReactions(old: [], new: old), "The chat just opened")
    }

    func testReactingToASentMessageDoesNotShowItAsSending() {
        let shown = [reacted("m1"), reacted("m2", isSending: true)]
        let pending = [reacted("m1", ["alice": .heart], isSending: true), reacted("m2", isSending: true), reacted("m3", isSending: true)]
        let result = TapbackLogic.keepingSent(pending, shown: shown)
        XCTAssertEqual(result.map(\.isSending), [false, true, true])
        XCTAssertEqual(result[0].tapbacks, ["alice": .heart])
        XCTAssertTrue(TapbackLogic.onlyAddsReactions(old: [shown[0]], new: [result[0]]))
        // Still on its way at the next update.
        XCTAssertEqual(TapbackLogic.keepingSent(pending, shown: result), result)

        let edited = [reacted("m1", text: "Edited", isSending: true)]
        XCTAssertEqual(TapbackLogic.keepingSent(edited, shown: shown), edited, "An edit is still being sent")
    }

    func testScrollMovesAlongWithANewReaction() {
        let tracker = ChatAutoScrollTracker()
        let now = Date(timeIntervalSince1970: 100)
        XCTAssertNotEqual(tracker.scrollAnimation(now: now), TapbackLogic.animation)
        tracker.reactionsAdded(now: now)
        XCTAssertEqual(tracker.scrollAnimation(now: now.addingTimeInterval(0.02)), TapbackLogic.animation)
        XCTAssertNotEqual(tracker.scrollAnimation(now: now.addingTimeInterval(1)), TapbackLogic.animation)
        // The correction after a scroll must not cut the animation off.
        XCTAssertLessThan(TapbackLogic.animationDuration, 0.3)
    }

    func testTapbackToggleAndAggregation() {
        XCTAssertEqual(TapbackLogic.toggled(nil, tapped: .heart), .heart)
        XCTAssertNil(TapbackLogic.toggled(.heart, tapped: .heart))
        XCTAssertEqual(TapbackLogic.toggled(.heart, tapped: .laugh), .laugh)

        let reacted = TapbackLogic.applying(.heart, from: "bob", to: [:])
        XCTAssertEqual(reacted["bob"], .heart)
        let switched = TapbackLogic.applying(.laugh, from: "bob", to: reacted)
        XCTAssertEqual(switched["bob"], .laugh)
        let cleared = TapbackLogic.applying(.laugh, from: "bob", to: switched)
        XCTAssertNil(cleared["bob"])

        let aggregates = TapbackLogic.aggregates(
            from: ["bob": .heart, "cara": .heart, "alice": .laugh],
            currentUid: "alice"
        )
        XCTAssertEqual(aggregates.map(\.tapback), [.heart, .laugh])
        XCTAssertEqual(aggregates.first?.count, 2)
        XCTAssertEqual(aggregates.last?.includesCurrentUser, true)
        XCTAssertEqual(Tapback.fromWire("❤️"), .heart)
    }

    func testReactionsKeepTheirStoredValues() {
        // Builds that only know the first three reactions read these names.
        XCTAssertEqual(Tapback(rawValue: "👍")?.rawValue, "thumbsUp")
        XCTAssertEqual(Tapback(rawValue: "❤️")?.rawValue, "heart")
        XCTAssertEqual(Tapback(rawValue: "😂")?.rawValue, "laugh")
        XCTAssertEqual(Tapback.party.rawValue, "🎉")
        for tapback in Tapback.quickPicks {
            XCTAssertEqual(Tapback.fromWire(tapback.rawValue), tapback)
            XCTAssertEqual(Tapback.fromWire(tapback.emoji), tapback)
        }
    }

    func testAnySingleEmojiIsAReaction() {
        for value in ["🔥", "👍🏽", "☺️", "✅", "©️", "1️⃣", "🇺🇸", "👨‍👩‍👧‍👦", "👩🏽‍❤️‍💋‍👨🏽", "🏳️‍🌈", "🏴󠁧󠁢󠁥󠁮󠁧󠁿"] {
            XCTAssertEqual(Tapback.fromWire(value)?.emoji, value)
        }
        for value in ["", "fire", "5", "日", "🎉🎉", "🎉 ", "🎉\n", "🇺"] {
            XCTAssertNil(Tapback.fromWire(value), value)
        }
        // Every emoji the system knows that is one code point (flags need two).
        for code in UInt32(0x80)...0x1FFFF {
            guard let scalar = Unicode.Scalar(code), scalar.properties.isEmojiPresentation,
                  !(0x1F1E6...0x1F1FF).contains(code) else { continue }
            XCTAssertNotNil(Tapback.fromWire(String(scalar)), "U+\(String(code, radix: 16))")
        }
    }

    func testMenuAndAggregatesIncludeOtherEmoji() throws {
        let fire = try XCTUnwrap(Tapback.fromWire("🔥"))
        XCTAssertEqual(TapbackLogic.menuChoices(current: nil), Tapback.quickPicks)
        XCTAssertEqual(TapbackLogic.menuChoices(current: .clap), Tapback.quickPicks)
        XCTAssertEqual(TapbackLogic.menuChoices(current: fire), Tapback.quickPicks + [fire])
        XCTAssertNil(TapbackLogic.toggled(fire, tapped: fire))

        let aggregates = TapbackLogic.aggregates(
            from: ["a": fire, "b": .party, "c": fire, "d": .heart],
            currentUid: "c"
        )
        XCTAssertEqual(aggregates.map(\.tapback), [.heart, .party, fire])
        XCTAssertEqual(aggregates.last?.userIds, ["a", "c"])
        XCTAssertEqual(aggregates.last?.includesCurrentUser, true)
    }

    func testQuickReactionsShowTheMostUsedFirst() throws {
        let fire = try XCTUnwrap(Tapback.fromWire("🔥"))
        let check = try XCTUnwrap(Tapback.fromWire("✅"))
        XCTAssertEqual(TapbackLogic.quickPicks(counts: [:]), Tapback.quickPicks)
        // The defaults fill the row, without repeating what is already there.
        XCTAssertEqual(
            TapbackLogic.quickPicks(counts: [.party: 2, fire: 5, .heart: 2, check: 0]),
            [fire, .heart, .party, .thumbsUp, .laugh, .thumbsDown, .surprised, .sad, .thanks]
        )

        // More different ones than there are spots: the least used are left out.
        let animals = try ["🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼", "🐨", "🐯"].map {
            try XCTUnwrap(Tapback.fromWire($0))
        }
        let counts = Dictionary(uniqueKeysWithValues: animals.enumerated().map { ($1, 20 - $0) })
        XCTAssertEqual(TapbackLogic.quickPicks(counts: counts), Array(animals.prefix(9)))
        // The user's own reaction is still offered, so it can be removed.
        XCTAssertEqual(
            TapbackLogic.menuChoices(current: .heart, counts: counts),
            Array(animals.prefix(9)) + [.heart]
        )
        XCTAssertEqual(TapbackLogic.menuChoices(current: animals[0], counts: counts), Array(animals.prefix(9)))
    }

    func testProfileReadsReactionCounts() {
        var data: [String: Any] = [
            "phoneNumber": "+15555550100", "displayName": "Dad", "createdAt": Date(), "updatedAt": Date()
        ]
        XCTAssertEqual(FirestoreMapper.userProfile(id: "u", data: data)?.reactionCounts, [:])
        data["reactionCounts"] = ["heart": 3, "🎉": NSNumber(value: 2), "fire": 9, "laugh": "x", "👏": 0] as [String: Any]
        XCTAssertEqual(FirestoreMapper.userProfile(id: "u", data: data)?.reactionCounts, [.heart: 3, .party: 2])
    }

    func testFirstReactionInTypedText() {
        XCTAssertEqual(TapbackLogic.firstReaction(in: "ok 👩🏽‍❤️‍💋‍👨🏽🎉")?.emoji, "👩🏽‍❤️‍💋‍👨🏽")
        XCTAssertEqual(TapbackLogic.firstReaction(in: "👍"), .thumbsUp)
        XCTAssertNil(TapbackLogic.firstReaction(in: "ok 5"))
    }

    @MainActor
    func testEmojiFieldReportsOnlyTheFirstEmojiHoweverItArrives() {
        let start = NSRange(location: 0, length: 0)
        let inserts: [(EmojiTextField, String) -> Void] = [
            { $0.insertText($1) },
            { XCTAssertFalse($0.textField($0, shouldChangeCharactersIn: start, replacementString: $1)) }
        ]
        for insert in inserts {
            let field = EmojiTextField()
            var picked: [String] = []
            field.onPick = { picked.append($0.emoji) }
            insert(field, "a")
            XCTAssertEqual(picked, [])
            insert(field, "👍🏽")
            insert(field, "🎉")
            XCTAssertEqual(picked, ["👍🏽"])
            XCTAssertEqual(field.text, "")
        }
    }

    @MainActor
    func testEmojiFieldHasNoEditMenu() {
        let field = EmojiTextField()
        let menu = field.delegate?.textField?(
            field,
            editMenuForCharactersIn: NSRange(location: 0, length: 0),
            suggestedActions: [UIAction(title: "AutoFill") { _ in }]
        )
        XCTAssertEqual(menu?.children.count, 0)
    }

    @MainActor
    func testEmojiFieldTakesFocusWithoutShowingOrTakingTouches() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let field = EmojiTextField(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        window.rootViewController?.view.addSubview(field)

        XCTAssertTrue(field.isFirstResponder)
        XCTAssertEqual(field.caretRect(for: field.beginningOfDocument), .zero)
        XCTAssertEqual(field.borderStyle, .none)
        XCTAssertNil(field.hitTest(.zero, with: nil))
    }

    @MainActor
    func testEmojiFieldClosesOnlyWhenTheKeyboardIsReallyDismissed() {
        let center = NotificationCenter.default
        let field = EmojiTextField()
        var closes = 0
        field.onClose = { closes += 1 }
        center.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        // Search Emoji may take the focus while the keyboard stays up.
        field.textFieldDidEndEditing(field)
        XCTAssertEqual(closes, 0)
        // Undocked on iPad: "hidden", but still being used.
        field.textFieldDidBeginEditing(field)
        center.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        XCTAssertEqual(closes, 0)
        field.textFieldDidEndEditing(field)
        XCTAssertEqual(closes, 1)
    }

    @MainActor
    func testEmojiFieldClosesWhenTheMessageBoxTakesTheKeyboard() {
        let field = EmojiTextField()
        var closes = 0
        field.onClose = { closes += 1 }
        NotificationCenter.default.post(name: UITextView.textDidBeginEditingNotification, object: nil)
        XCTAssertEqual(closes, 1)
    }

    @MainActor
    func testEmojiReactionKeyboardOpensPicksClosesAndOpensAgain() async throws {
        try XCTSkipIf(EmojiTextField.emojiInputMode == nil, "The Emoji keyboard is off on this simulator")
        @MainActor final class Model: ObservableObject {
            @Published var target: Message?
            var picked: [String] = []
        }
        struct Host: View {
            @ObservedObject var model: Model
            var body: some View {
                Color.clear.modifier(EmojiReactionKeyboard(target: $model.target) { tapback, message in
                    model.picked.append(tapback.emoji + message.id)
                })
            }
        }
        func emojiField(in view: UIView) -> EmojiTextField? {
            view as? EmojiTextField ?? view.subviews.lazy.compactMap { emojiField(in: $0) }.first
        }
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(30)) }
            XCTAssertTrue(condition())
        }
        let model = Model()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let message = Message(id: "m1", chatId: "c", senderId: "a", type: .text, text: "hi", createdAt: Date())

        // Dismissed without a pick.
        model.target = message
        try await waitUntil { emojiField(in: window)?.isFirstResponder == true }
        XCTAssertNil(window.rootViewController?.presentedViewController)
        emojiField(in: window)?.resignFirstResponder()
        try await waitUntil { model.target == nil && emojiField(in: window) == nil }
        XCTAssertEqual(model.picked, [])

        // Opens again for the same message, and a pick closes it.
        model.target = message
        try await waitUntil { emojiField(in: window)?.isFirstResponder == true }
        emojiField(in: window)?.insertText("🎉")
        try await waitUntil { model.target == nil && emojiField(in: window) == nil }
        XCTAssertEqual(model.picked, ["🎉m1"])
    }

    func testReactionPillsWrapWhenTheyRunOutOfWidth() {
        let sizes = Array(repeating: CGSize(width: 30, height: 20), count: 5)
        XCTAssertEqual(WrappingRow.arrange(sizes, spacing: 4, maxWidth: nil).size, CGSize(width: 166, height: 20))
        let wrapped = WrappingRow.arrange(sizes, spacing: 4, maxWidth: 70)
        XCTAssertEqual(wrapped.size, CGSize(width: 64, height: 68))
        XCTAssertEqual(wrapped.origins.last, CGPoint(x: 0, y: 48))
    }

    func testNotificationRouting() {
        XCTAssertEqual(NotificationRouting.chatId(from: ["chatId": "alice_bob"]), "alice_bob")
        XCTAssertTrue(NotificationRouting.shouldSuppressForegroundBanner(viewingChatId: "c1", payloadChatId: "c1"))
        XCTAssertFalse(NotificationRouting.shouldSuppressForegroundBanner(viewingChatId: "c1", payloadChatId: "c2"))
        XCTAssertFalse(NotificationRouting.shouldSuppressForegroundBanner(viewingChatId: nil, payloadChatId: "c1"))
    }

    func testOpeningAChatClearsItsNotificationsButNotReminders() {
        XCTAssertTrue(NotificationRouting.isCleared(["chatId": "c1", "messageId": "m1", "type": "text"], byOpening: "c1"))
        XCTAssertTrue(NotificationRouting.isCleared(["chatId": "c1", "type": "joinRequest"], byOpening: "c1"))
        XCTAssertFalse(NotificationRouting.isCleared(["chatId": "c2", "messageId": "m1", "type": "text"], byOpening: "c1"))
        XCTAssertFalse(NotificationRouting.isCleared(["chatId": "c1", "type": "eventReminder"], byOpening: "c1"))
        XCTAssertFalse(NotificationRouting.isCleared([:], byOpening: "c1"))
    }

    func testMessagesReadOnAnotherDeviceClearTheirNotifications() {
        let read = Date(timeIntervalSince1970: 1_000)
        func chat(_ id: String, lastReadAt: [String: Date]) -> Chat {
            Chat(id: id, memberIds: ["me", "brenda"], createdBy: "me", createdAt: read, updatedAt: read, lastReadAt: lastReadAt)
        }
        let readAt = ReadReceiptLogic.readTimes(
            chats: [chat("c1", lastReadAt: ["me": read, "brenda": read.addingTimeInterval(60)]), chat("c2", lastReadAt: ["brenda": read])],
            currentUid: "me"
        )
        XCTAssertEqual(readAt, ["c1": read])

        let push: [AnyHashable: Any] = ["chatId": "c1", "messageId": "m1", "type": "text"]
        XCTAssertTrue(NotificationRouting.isRead(push, deliveredAt: read.addingTimeInterval(-5), readAt: readAt))
        // Arrived after the chat was last read.
        XCTAssertFalse(NotificationRouting.isRead(push, deliveredAt: read.addingTimeInterval(5), readAt: readAt))
        // Never read, and not about a message (a reminder, or a reply that wasn't sent).
        XCTAssertFalse(NotificationRouting.isRead(["chatId": "c2", "messageId": "m1"], deliveredAt: .distantPast, readAt: readAt))
        XCTAssertFalse(NotificationRouting.isRead(["chatId": "c1"], deliveredAt: .distantPast, readAt: readAt))
    }
}

/// The message box itself, with dictation played by direct writes into its text view.
@MainActor
final class ComposerInputViewTests: XCTestCase {
    private let sent = "Yeah, I just fixed push notifications"

    private func makeBox() -> (ComposerInputView, () -> String) {
        var reported = ""
        let box = ComposerInputView()
        box.frame = CGRect(x: 0, y: 0, width: 250, height: 100)
        box.onTextChange = { reported = $0 }
        return (box, { reported })
    }

    private func drainMainQueue() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 1)
    }

    func testSendingDictatedTextIgnoresTheOldTextView() {
        let (box, reported) = makeBox()
        let old = box.textView
        old.insertText(sent)
        XCTAssertEqual(reported(), sent)

        XCTAssertEqual(box.takeText(), sent)
        XCTAssertFalse(box.textView === old)
        old.insertText(sent)
        drainMainQueue()
        XCTAssertEqual(box.textView.text, "")
        XCTAssertEqual(reported(), "")
    }

    func testClearsDictationThatFollowsIntoTheNewTextView() {
        let (box, reported) = makeBox()
        box.textView.insertText(sent)
        _ = box.takeText()

        box.textView.insertText(sent)
        XCTAssertEqual(box.textView.text, "")
        // Written straight into the storage, without any delegate call.
        box.textView.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: sent)
        drainMainQueue()
        XCTAssertEqual(box.textView.text, "")
        XCTAssertEqual(reported(), "")
    }

    func testTypingKeepsTheTextViewAndTheNextMessage() {
        let (box, reported) = makeBox()
        let view = box.textView
        "Hi all".forEach { view.insertText(String($0)) }
        XCTAssertEqual(box.takeText(), "Hi all")
        XCTAssertTrue(box.textView === view)
        "Hi".forEach { view.insertText(String($0)) }
        drainMainQueue()
        XCTAssertEqual(reported(), "Hi")
        XCTAssertEqual(view.text, "Hi")
    }

    /// The box inside SwiftUI and a window, as in a chat: it grows with the text, and sending
    /// empties it, shrinks it, and keeps the keyboard.
    func testSendInALiveScreenKeepsTheKeyboardAndShrinks() throws {
        final class Model: ObservableObject { @Published var draft = "" }
        struct Screen: View {
            @ObservedObject var model: Model
            let composer: ComposerController
            var body: some View { ComposerTextField(text: $model.draft, controller: composer) }
        }
        let model = Model()
        let composer = ComposerController()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: Screen(model: model, composer: composer))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            window.layoutIfNeeded()
        }
        settle()
        let box = try XCTUnwrap(composer.inputView)
        let oneLine = box.bounds.height
        XCTAssertTrue(box.textView.becomeFirstResponder())

        let long = Array(repeating: sent, count: 4).joined(separator: " ")
        box.textView.insertText(long)
        settle()
        XCTAssertEqual(model.draft, long)
        XCTAssertGreaterThan(box.bounds.height, oneLine * 2)
        XCTAssertEqual(box.textView.contentOffset.y, 0, accuracy: 1)

        XCTAssertEqual(composer.takeText(), long)
        settle()
        XCTAssertTrue(box.textView.isFirstResponder)
        XCTAssertEqual(box.subviews.filter { $0 is UITextView }.count, 1)
        XCTAssertEqual(model.draft, "")
        XCTAssertEqual(box.bounds.height, oneLine, accuracy: 1)
    }

    // MARK: Pasting photos (#34)

    private func photo(width: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: 20), format: format).pngData {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: width, height: 20))
        }
    }

    func testPlaceholderSaysYak() {
        let (box, _) = makeBox()
        XCTAssertEqual(box.subviews.compactMap { ($0 as? UILabel)?.text }, ["Yak"])
        XCTAssertEqual(box.textView.accessibilityLabel, "Yak")
    }

    func testPastedPhotosAreHandedOverInOrder() throws {
        let (box, reported) = makeBox()
        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.items = [["public.png": photo(width: 30)], ["public.png": photo(width: 40)]]
        let pasted = expectation(description: "photos")
        var photos: [Data?] = []
        box.onPastePhotos = { photos = $0; pasted.fulfill() }
        // Also after a send replaced the text view.
        box.textView.insertText(sent)
        _ = box.takeText()
        box.textView.pasteboard = pasteboard

        XCTAssertTrue(box.textView.canPerformAction(#selector(UIResponder.paste(_:)), withSender: nil))
        box.textView.paste(nil)
        wait(for: [pasted], timeout: 5)
        let widths = try photos.map { try ImageProcessor.prepareUpload(from: XCTUnwrap($0)).full.pixelSize.width }
        XCTAssertEqual(widths, [30, 40])
        XCTAssertEqual(box.textView.text, "")
        XCTAssertEqual(reported(), "")
    }

    func testPhotoHandedOverByTheSystemIsPasted() {
        let (box, _) = makeBox()
        let pasted = expectation(description: "photo")
        let data = photo(width: 30)
        box.onPastePhotos = { XCTAssertEqual($0, [data]); pasted.fulfill() }
        let provider = NSItemProvider(item: data as NSData, typeIdentifier: "public.png")
        XCTAssertTrue(box.textView.canPaste([provider]))
        box.textView.paste(itemProviders: [provider])
        wait(for: [pasted], timeout: 5)
    }

    func testOnlyPhotosWithoutTextArePastedAsPhotos() {
        XCTAssertTrue(PastedPhotos.shouldPaste(itemTypes: [["public.heic"]]))
        XCTAssertTrue(PastedPhotos.shouldPaste(itemTypes: [["public.url", "public.jpeg"]]))
        XCTAssertFalse(PastedPhotos.shouldPaste(itemTypes: [["public.utf8-plain-text"]]))
        XCTAssertFalse(PastedPhotos.shouldPaste(itemTypes: [["public.utf8-plain-text", "public.png"]]))
        XCTAssertFalse(PastedPhotos.shouldPaste(itemTypes: [["public.mpeg-4"]]))
        XCTAssertFalse(PastedPhotos.shouldPaste(itemTypes: []))
    }

    func testGifIsPastedInsteadOfAStillVersion() {
        XCTAssertEqual(PastedPhotos.photoType(in: ["public.png", "public.jpeg", "com.compuserve.gif"]), "com.compuserve.gif")
        XCTAssertEqual(PastedPhotos.photoType(in: ["public.url", "public.jpeg", "public.png"]), "public.jpeg")
        XCTAssertNil(PastedPhotos.photoType(in: ["public.url"]))
    }

    func testFailedSendPutsTheTextBack() {
        let (box, _) = makeBox()
        box.textView.insertText(sent)
        _ = box.takeText()
        box.showText(sent)
        drainMainQueue()
        XCTAssertEqual(box.textView.text, sent)
        XCTAssertEqual(box.takeText(), sent)
    }
}

/// Issue #22: long drafts must not be cropped in the composer.
@MainActor
final class ComposerTextFieldTests: XCTestCase {
    private func height(lines: Int) -> CGFloat {
        let text = Array(repeating: "Line", count: lines).joined(separator: "\n")
        let host = UIHostingController(
            rootView: ComposerTextField(text: .constant(text))
                .environment(\.verticalSizeClass, .regular)
                .environment(\.dynamicTypeSize, .large)
        )
        return host.sizeThatFits(in: CGSize(width: 250, height: 2000)).height
    }

    func testFieldGrowsToSevenLinesThenStops() {
        let one = height(lines: 1)
        let seven = height(lines: 7)
        XCTAssertGreaterThan(height(lines: 3), one)
        XCTAssertGreaterThan(seven, height(lines: 6))
        // Every one of the seven lines has its full height.
        XCTAssertGreaterThanOrEqual(seven - one, 6 * 20)
        XCTAssertEqual(height(lines: 8), seven, accuracy: 1)
        XCTAssertEqual(height(lines: 60), seven, accuracy: 1)
    }

    func testFewerLinesWhereSevenWouldNotFit() {
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: false, isAccessibilitySize: false), 7)
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: false, isAccessibilitySize: true), 4)
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: true, isAccessibilitySize: false), 3)
        XCTAssertEqual(ComposerTextField.maxLines(isShortScreen: true, isAccessibilitySize: true), 1)
    }
}

/// Typing and reading write only when there is something to tell (#259).
final class FewerChatWritesTests: XCTestCase {
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    /// Bob wrote at 50, Alice last read at 40.
    private func chat(
        lastSender: String = "bob", lastAt: TimeInterval = 50, readAt: TimeInterval? = 40, markedAt: TimeInterval? = nil
    ) -> Chat {
        var chat = Chat(
            id: "alice_bob", memberIds: ["alice", "bob"], createdBy: "alice", createdAt: at(1), updatedAt: at(lastAt),
            lastMessageSenderId: lastSender, lastMessageAt: at(lastAt)
        )
        chat.lastReadAt["alice"] = readAt.map(at)
        chat.markedUnreadAt["alice"] = markedAt.map(at)
        return chat
    }

    private func message(_ sender: String, _ seconds: TimeInterval, type: MessageType = .text) -> Message {
        Message(id: "m\(seconds)", chatId: "alice_bob", senderId: sender, type: type, text: "Hi", createdAt: at(seconds))
    }

    private func mark(_ chat: Chat, _ messages: Message...) -> ReadMarker.Mark? {
        ReadMarker().next(chat: chat, messages: messages, currentUid: "alice")
    }

    func testTypingIsPublishedEveryFiveSecondsAndClearedOnce() {
        let pulse = TypingPulse()
        XCTAssertFalse(pulse.stopped(), "nothing was published")
        XCTAssertTrue(pulse.typed(now: at(10)))
        XCTAssertFalse(pulse.typed(now: at(14.9)))
        XCTAssertTrue(pulse.typed(now: at(15)))
        XCTAssertTrue(pulse.stopped())
        XCTAssertFalse(pulse.stopped())
        XCTAssertTrue(pulse.typed(now: at(15.1)), "typing again shows right away")
    }

    func testTypingStaysBetweenPulses() {
        func typists(at now: TimeInterval) -> [String] {
            TypingPresence.activeTypistIds(typingAt: ["bob": at(10)], excluding: "alice", now: at(now))
        }
        XCTAssertEqual(typists(at: 10 + TypingPresence.throttle + 3), ["bob"])
        XCTAssertEqual(typists(at: 18.6), [])
    }

    func testOlderVersionsStillShowAsTyping() {
        XCTAssertEqual(
            TypingPresence.combined(["bob": at(9), "cara": at(4)], olderVersions: ["bob": at(2), "dan": at(5)]),
            ["bob": at(9), "cara": at(4), "dan": at(5)]
        )
        XCTAssertEqual(FirestoreMapper.typingAt(["updatedAt": at(20)]), at(20))
        XCTAssertNil(FirestoreMapper.typingAt([:]))
    }

    func testAReadChatIsNotMarkedAgain() {
        XCTAssertNil(mark(chat(readAt: 50), message("bob", 50)))
        XCTAssertNil(mark(chat(lastSender: "alice"), message("bob", 30), message("alice", 50)))
        XCTAssertNil(mark(chat(readAt: 50), message("bob", 60, type: .memberAdded)))
    }

    func testWhatIsUnreadIsMarked() {
        XCTAssertNotNil(mark(chat()))
        XCTAssertNotNil(mark(chat(lastSender: "alice", readAt: nil)), "first visit")
        XCTAssertNotNil(mark(chat(lastSender: "alice", readAt: 60, markedAt: 70)), "marked unread")
        XCTAssertNil(mark(chat(lastSender: "alice", readAt: 60, markedAt: 55)), "read after that")
        // Bob's message came in while Alice was sending hers.
        XCTAssertNotNil(mark(chat(lastSender: "alice"), message("bob", 45), message("alice", 50)))
    }

    func testAMessageIsMarkedOnceHoweverItArrives() {
        let marker = ReadMarker()
        // The message shows before the chat's own document has changed.
        let before = chat(lastSender: "alice", lastAt: 30)
        XCTAssertNotNil(marker.next(chat: before, messages: [message("bob", 50)], currentUid: "alice"))
        // The time of the write isn't known yet, or this phone's clock is behind.
        XCTAssertNil(marker.next(chat: chat(), messages: [message("bob", 50)], currentUid: "alice"))
        XCTAssertNotNil(marker.next(chat: chat(lastAt: 55), messages: [message("bob", 55)], currentUid: "alice"))
    }

    func testAFailedMarkIsTriedAgain() throws {
        let marker = ReadMarker()
        let mark = try XCTUnwrap(marker.next(chat: chat(), messages: [], currentUid: "alice"))
        XCTAssertNil(marker.next(chat: chat(), messages: [], currentUid: "alice"))
        marker.failed(mark)
        XCTAssertEqual(marker.next(chat: chat(), messages: [], currentUid: "alice"), mark)
    }
}
