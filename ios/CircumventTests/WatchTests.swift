import XCTest
import UIKit
@testable import Circumvent

final class WatchPayloadTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private lazy var profiles = [
        "me": person("me", "Kraig W"), "b": person("b", "Brenda W"), "l": person("l", "Logan W")
    ]

    private func person(_ uid: String, _ name: String) -> PublicProfile {
        PublicProfile(uid: uid, displayName: name, avatarColor: "#2F5D8C", updatedAt: start)
    }

    private func chat(_ id: String, members: [String] = ["me", "b"], group: Bool = false, title: String? = nil) -> Chat {
        var chat = Chat(id: id, memberIds: members, isGroup: group, title: title, createdBy: "me", createdAt: start, updatedAt: start)
        chat.lastMessageText = "Hello"
        chat.lastMessageSenderId = "b"
        chat.lastMessageAt = start
        return chat
    }

    private func roundTrip<Value: Codable & Equatable>(_ value: Value) -> Value? {
        WatchLink.decode(Value.self, from: WatchLink.encode(value))
    }

    func testRequestsAndResponsesSurviveTheTrip() {
        let out = WatchOutgoing(id: "m1", uid: "me", chatId: "c", text: "On my way 👍", date: start)
        let requests: [WatchRequest] = [
            .snapshot, .thread(chatId: "c"), .image(chatId: "c", messageId: "m"), .send(out),
            .react(WatchReactionChange(uid: "me", chatId: "c", messageId: "m", emoji: nil))
        ]
        for request in requests { XCTAssertEqual(roundTrip(request), request) }
        let responses: [WatchResponse] = [
            .snapshot(WatchPayloads.snapshot(uid: "me", chats: [chat("c")], own: nil, profiles: profiles, at: start)),
            .image(Data([1, 2])), .image(nil), .sent(messageId: "m1", .waiting), .reacted(true),
            .unread(count: 3, madeAt: start), .unavailable(chatId: "c"), .unavailable(chatId: nil)
        ]
        for response in responses { XCTAssertEqual(roundTrip(response), response) }
        XCTAssertNil(WatchLink.decode(WatchRequest.self, from: [:]))
        XCTAssertNil(WatchLink.decode(WatchRequest.self, from: ["payload": Data("x".utf8)]))
        // WatchConnectivity only takes property lists.
        XCTAssertTrue(PropertyListSerialization.propertyList(WatchLink.encode(requests[3]), isValidFor: .binary))
    }

    func testChatListHasNamesPreviewsAndUnread() {
        var renamed = chat("dm")
        renamed.memberDisplayNames = ["b": "Bren"]
        var muted = chat("group", members: ["me", "b", "l"], group: true, title: "Family")
        muted.mutedBy = ["me": true]
        var hidden = chat("hidden")
        hidden.hiddenAt = ["me": start]
        var read = chat("read", members: ["me", "l"])
        read.lastReadAt = ["me": start]
        let snapshot = WatchPayloads.snapshot(
            uid: "me", chats: [renamed, muted, hidden, read], own: nil, profiles: profiles, at: start
        )
        XCTAssertEqual(snapshot.chats.map(\.id), ["dm", "group", "read"])
        XCTAssertEqual(snapshot.chats.map(\.title), ["Bren", "Family", "Logan W"])
        XCTAssertEqual(snapshot.chats.map(\.preview), ["Hello", "Brenda: Hello", "Hello"])
        XCTAssertEqual(snapshot.chats.map(\.isUnread), [true, true, false])
        XCTAssertEqual(snapshot.unreadCount, 1, "Like the app icon: muted chats don't count")
        XCTAssertEqual(snapshot.reactions.count, WatchPayloads.reactionChoices)
    }

    func testThreadHasSendersReactionsAndPictures() {
        let group = chat("g", members: ["me", "b", "l"], group: true, title: "Family")
        let messages = [
            Message(id: "1", chatId: "g", senderId: "b", type: .image, mediaPath: "p", thumbnailPath: "t",
                    createdAt: start, tapbacks: ["me": .heart, "l": .heart]),
            Message(id: "2", chatId: "g", senderId: "me", type: .text, text: "Hi", createdAt: start, isSending: true),
            Message(id: "3", chatId: "g", senderId: "l", type: .image, createdAt: start, isDeleted: true),
            Message(id: "4", chatId: "g", senderId: "me", type: .memberAdded, text: "Kraig added Logan", createdAt: start)
        ]
        let thread = WatchPayloads.thread(chat: group, messages: messages, uid: "me", profiles: profiles, at: start)
        let shown = thread.messages
        XCTAssertEqual(shown.map(\.senderName), ["Brenda W", nil, "Logan W", nil])
        XCTAssertEqual(shown.map(\.hasImage), [true, false, false, false])
        XCTAssertEqual(shown.map(\.canReact), [true, false, false, false])
        XCTAssertEqual(shown.map(\.isMine), [false, true, false, false])
        XCTAssertEqual(shown.map(\.isSystem), [false, false, false, true])
        XCTAssertEqual(shown[0].reactions, [WatchReaction(emoji: "❤️", count: 2, isMine: true)])
        XCTAssertEqual(shown[1].status, .sending)
    }

    func testLongThreadsFitInOneTransferAndKeepTheNewest() throws {
        let messages = (0..<60).map {
            Message(id: "\($0)", chatId: "c", senderId: "b", type: .text,
                    text: String(repeating: "🐃", count: 4000), createdAt: start.addingTimeInterval(Double($0)))
        }
        let thread = WatchPayloads.thread(chat: chat("c"), messages: messages, uid: "me", profiles: profiles)
        XCTAssertEqual(thread.messages.last?.id, "59")
        XCTAssertLessThanOrEqual(thread.messages.count, WatchLink.maxMessages)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(thread).count, WatchLink.maxPayloadBytes)
    }

    func testPicturesFitInOneTransfer() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Noise is the hardest to compress.
        let noise = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { context in
            for x in stride(from: 0, to: 400, by: 4) {
                for y in stride(from: 0, to: 400, by: 4) {
                    UIColor(hue: .random(in: 0...1), saturation: 1, brightness: .random(in: 0...1), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
        let small = try XCTUnwrap(WatchImage.jpeg(from: XCTUnwrap(noise.jpegData(compressionQuality: 1))))
        XCTAssertLessThanOrEqual(small.count, WatchImage.maxBytes)
        XCTAssertNil(WatchImage.jpeg(from: Data("no picture".utf8)))
    }

    /// App Store Connect refuses the app when these differ.
    func testWatchAppHasTheSameVersionAsTheApp() throws {
        let watch = Bundle.main.bundleURL.appending(path: "Watch/Yak Yak Watch.app")
        let bundles = [watch, watch.appending(path: "PlugIns/WatchWidget.appex")]
        for url in bundles {
            let bundle = try XCTUnwrap(Bundle(url: url), url.path)
            for key in ["CFBundleVersion", "CFBundleShortVersionString"] {
                XCTAssertEqual(
                    bundle.object(forInfoDictionaryKey: key) as? String,
                    Bundle.main.object(forInfoDictionaryKey: key) as? String, "\(url.lastPathComponent) \(key)"
                )
            }
            XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "Yak Yak")
        }
    }
}

final class WatchInboxTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func signedIn(_ uid: String? = "me", at seconds: Double = 0) -> WatchSnapshot {
        WatchSnapshot(uid: uid, madeAt: start.addingTimeInterval(seconds))
    }

    private func message(_ id: String, at seconds: Double = 0, reactions: [WatchReaction] = []) -> WatchMessage {
        WatchMessage(id: id, isMine: false, text: id, date: start.addingTimeInterval(seconds), reactions: reactions)
    }

    private func thread(_ messages: [WatchMessage], at seconds: Double = 0) -> WatchThread {
        WatchThread(chatId: "c", messages: messages, madeAt: start.addingTimeInterval(seconds))
    }

    func testOlderNewsIsIgnored() {
        var inbox = WatchInbox()
        XCTAssertTrue(inbox.apply(signedIn(at: 10)))
        XCTAssertFalse(inbox.apply(signedIn(nil, at: 5)))
        XCTAssertEqual(inbox.uid, "me")
        XCTAssertTrue(inbox.apply(thread([message("new")], at: 10)))
        XCTAssertFalse(inbox.apply(thread([message("old")], at: 5)))
        XCTAssertEqual(inbox.messages(in: "c")?.map(\.id), ["new"])
    }

    func testSigningOutRemovesEverything() {
        var inbox = WatchInbox()
        inbox.apply(signedIn())
        inbox.apply(thread([message("a")]))
        XCTAssertNotNil(inbox.write("Hi", chatId: "c"))
        inbox.apply(signedIn(nil, at: 1))
        XCTAssertNil(inbox.messages(in: "c"))
        XCTAssertTrue(inbox.outgoing.isEmpty)
        XCTAssertNil(inbox.write("Hi", chatId: "c"), "Nobody to send it as")
        XCTAssertFalse(inbox.apply(thread([message("late")], at: 2)))
    }

    func testAWrittenMessageStaysUntilTheChatHasIt() throws {
        var inbox = WatchInbox()
        inbox.apply(signedIn())
        inbox.apply(thread([message("a")]))
        XCTAssertNil(inbox.write("  \n", chatId: "c"))
        let sent = try XCTUnwrap(inbox.write(" Hi ", chatId: "c", at: start.addingTimeInterval(1)))
        XCTAssertEqual(sent.text, "Hi")
        XCTAssertEqual(sent.uid, "me")
        XCTAssertEqual(sent.id.count, 20)
        XCTAssertEqual(inbox.messages(in: "c")?.last?.status, .sending)
        XCTAssertEqual(inbox.interrupted, [sent])
        inbox.markQueued(sent.id)
        XCTAssertEqual(inbox.messages(in: "c")?.last?.status, .queued)
        XCTAssertTrue(inbox.interrupted.isEmpty)
        inbox.finish(sent.id, .sent)
        XCTAssertEqual(inbox.messages(in: "c")?.map(\.id), ["a", sent.id])
        inbox.apply(thread([message("a"), message(sent.id, at: 1)], at: 2))
        XCTAssertEqual(inbox.messages(in: "c")?.map(\.id), ["a", sent.id])
        XCTAssertTrue(inbox.outgoing.isEmpty)
    }

    func testOnlySentMessagesAreDroppedWhenTheChatMovedOn() throws {
        var inbox = WatchInbox()
        inbox.apply(signedIn())
        let sent = try XCTUnwrap(inbox.write("Sent", chatId: "c", at: start))
        let failed = try XCTUnwrap(inbox.write("Failed", chatId: "c", at: start))
        inbox.finish(sent.id, .sent)
        inbox.finish(failed.id, .failed)
        inbox.apply(thread([message("later", at: 60)], at: 60))
        XCTAssertEqual(inbox.outgoing.map(\.message), [failed])
        inbox.discard(failed.id)
        XCTAssertTrue(inbox.outgoing.isEmpty)
    }

    func testReactionsShowRightAway() {
        var inbox = WatchInbox()
        inbox.apply(signedIn())
        inbox.apply(thread([message("a", reactions: [WatchReaction(emoji: "👍", count: 1, isMine: false)])]))
        func shown() -> [WatchReaction]? { inbox.messages(in: "c")?.first?.reactions }

        XCTAssertEqual(inbox.toggleReaction("👍", messageId: "a", chatId: "c")?.emoji, "👍")
        XCTAssertEqual(shown(), [WatchReaction(emoji: "👍", count: 2, isMine: true)])
        XCTAssertEqual(inbox.toggleReaction("❤️", messageId: "a", chatId: "c")?.emoji, "❤️")
        XCTAssertEqual(shown(), [
            WatchReaction(emoji: "👍", count: 1, isMine: false), WatchReaction(emoji: "❤️", count: 1, isMine: true)
        ])
        let removed = inbox.toggleReaction("❤️", messageId: "a", chatId: "c")
        XCTAssertNotNil(removed)
        XCTAssertNil(removed?.emoji)
        XCTAssertEqual(shown(), [WatchReaction(emoji: "👍", count: 1, isMine: false)])
        XCTAssertNil(inbox.toggleReaction("❤️", messageId: "gone", chatId: "c"))
    }

    func testComplicationIsOnlyDrawnAgainForNews() {
        let old = WatchUnreadStore.Unread(count: 2, madeAt: start)
        XCTAssertTrue(WatchUnreadStore.isNews(old, after: nil))
        XCTAssertFalse(WatchUnreadStore.isNews(.init(count: 2, madeAt: start.addingTimeInterval(1)), after: old))
        XCTAssertFalse(WatchUnreadStore.isNews(.init(count: 1, madeAt: start.addingTimeInterval(-1)), after: old))
        XCTAssertTrue(WatchUnreadStore.isNews(.init(count: 1, madeAt: start.addingTimeInterval(1)), after: old))
    }
}

@MainActor
final class WatchRequestHandlerTests: XCTestCase {
    private var defaults: UserDefaults!
    private var uid: String? = "me"
    private var outcome = NotificationReplySender.Outcome.sent
    private var sent: [WatchOutgoing] = []
    private var reactions: [Tapback?] = []

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "WatchTests")
        defaults.removePersistentDomain(forName: "WatchTests")
    }

    private func handler() -> WatchRequestHandler {
        WatchRequestHandler(defaults: defaults, actions: .init(
            currentUid: { self.uid },
            snapshot: { WatchSnapshot(uid: $0, madeAt: Date()) },
            thread: { _, _ in nil },
            image: { _, _ in nil },
            send: { message in
                self.sent.append(message)
                try? await Task.sleep(for: .milliseconds(50))
                return self.outcome
            },
            react: { _, _, _, tapback in
                self.reactions.append(tapback)
                return true
            }
        ))
    }

    private func outgoing(_ id: String = "m1", uid: String = "me") -> WatchOutgoing {
        WatchOutgoing(id: id, uid: uid, chatId: "c", text: "Hi", date: Date())
    }

    func testAMessageHandedOverTwiceIsSentOnce() async {
        let handler = handler()
        async let first = handler.answer(.send(outgoing()))
        async let second = handler.answer(.send(outgoing()))
        let answers = await [first, second]
        XCTAssertEqual(answers, [.sent(messageId: "m1", .sent), .sent(messageId: "m1", .sent)])
        // Also after the app was closed in between.
        let later = await self.handler().answer(.send(outgoing()))
        XCTAssertEqual(later, .sent(messageId: "m1", .sent))
        XCTAssertEqual(sent.count, 1)
    }

    func testTheWatchHearsHowItWent() async {
        let handler = handler()
        for (id, outcome, result) in [
            ("a", NotificationReplySender.Outcome.waiting, WatchSendResult.waiting),
            ("b", .failed, .failed), ("c", .unavailable, .failed)
        ] {
            self.outcome = outcome
            let answer = await handler.answer(.send(outgoing(id)))
            XCTAssertEqual(answer, .sent(messageId: id, result))
        }
    }

    func testNothingIsSentAsSomeoneElse() async {
        let handler = handler()
        let send = await handler.answer(.send(outgoing(uid: "other")))
        XCTAssertEqual(send, .sent(messageId: "m1", .failed))
        let react = await handler.answer(.react(.init(uid: "other", chatId: "c", messageId: "m", emoji: "👍")))
        XCTAssertEqual(react, .reacted(false))
        uid = nil
        let signedOut = await handler.answer(.send(outgoing()))
        XCTAssertEqual(signedOut, .sent(messageId: "m1", .failed))
        uid = "me"
        let missing = await handler.answer(.thread(chatId: "c"))
        XCTAssertEqual(missing, .unavailable(chatId: "c"))
        uid = nil
        guard case .snapshot(let snapshot) = await handler.answer(.thread(chatId: "c")) else {
            return XCTFail("Should say that nobody is signed in")
        }
        XCTAssertNil(snapshot.uid)
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(reactions.isEmpty)
    }

    func testReactions() async {
        let handler = handler()
        func react(_ emoji: String?) async -> WatchResponse {
            await handler.answer(.react(.init(uid: "me", chatId: "c", messageId: "m", emoji: emoji)))
        }
        let added = await react("👍"), removed = await react(nil), unknown = await react("abc")
        XCTAssertEqual([added, removed, unknown], [.reacted(true), .reacted(true), .reacted(false)])
        XCTAssertEqual(reactions, [.thumbsUp, nil])
    }
}

@MainActor
final class NotificationActionTests: XCTestCase {
    private struct Refused: Error {}

    func testReactionButtonsCarryTheirEmoji() {
        for reaction in PushNotificationService.reactions {
            let action = NotificationRouting.reactionAction(reaction.emoji)
            XCTAssertEqual(NotificationRouting.reaction(fromAction: action).flatMap(Tapback.init(rawValue:)), reaction)
        }
        XCTAssertNil(NotificationRouting.reaction(fromAction: NotificationRouting.replyAction))
        XCTAssertLessThanOrEqual(PushNotificationService.reactions.count, 3)
    }

    func testReadsTheMessageAndBadgeOfAPush() {
        let push: [AnyHashable: Any] = ["messageId": "m1", "aps": ["badge": 4]]
        XCTAssertEqual(NotificationRouting.messageId(from: push), "m1")
        XCTAssertEqual(NotificationRouting.badge(from: push), 4)
        XCTAssertNil(NotificationRouting.messageId(from: ["messageId": ""]))
        XCTAssertNil(NotificationRouting.badge(from: ["aps": ["sound": "default"]]))
    }

    func testAReactionIsOnlyLostWhenRefused() async {
        let saved = await MessageReactionSender.set(timeout: 5) {}
        XCTAssertTrue(saved)
        let refused = await MessageReactionSender.set(timeout: 5) { throw Refused() }
        XCTAssertFalse(refused)
        // Offline: Firestore still has it.
        let offline = await MessageReactionSender.set(timeout: 0.05) { try await Task.sleep(for: .seconds(1)) }
        XCTAssertTrue(offline)
    }

    func testAReplyFromTheWatchKeepsItsIdAndTellsHowItWent() async {
        let defaults = UserDefaults(suiteName: "WatchReplyTests")!
        defaults.removePersistentDomain(forName: "WatchReplyTests")
        var ids: [String] = []
        func sender(_ send: @escaping (NotificationReply) async throws -> Void) -> NotificationReplySender {
            NotificationReplySender(store: NotificationReplyStore(defaults: defaults), timeout: 0.2, actions: .init(
                newMessageId: { _ in "new" }, send: { ids.append($0.id); try await send($0) },
                wasSent: { _ in nil }, afterSending: { _ in }, showNotice: { _, _, _, _ in }, removeNotice: { _ in }
            ))
        }
        let sent = await sender { _ in }.send("Hi", chatId: "c", uid: "me", messageId: "w1")
        let failed = await sender { _ in throw Refused() }.send("Hi", chatId: "c", uid: "me", messageId: "w2")
        let waiting = await sender { _ in try await Task.sleep(for: .seconds(2)) }.send("Hi", chatId: "c", uid: "me")
        let nobody = await sender { _ in }.send("Hi", chatId: "c", uid: nil)
        XCTAssertEqual([sent, failed, waiting, nobody], [.sent, .failed, .waiting, .unavailable])
        XCTAssertEqual(ids, ["w1", "w2", "new"])
    }
}
