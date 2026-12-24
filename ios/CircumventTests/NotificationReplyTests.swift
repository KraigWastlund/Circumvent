import XCTest
@testable import Circumvent

/// Issue #74: replying from a notification.
@MainActor
final class NotificationReplyTests: XCTestCase {
    private struct Refused: Error {}

    private var defaults: UserDefaults!
    private var store: NotificationReplyStore!
    private var notices: [NotificationReplyNotice] = []
    private var removedNotices: [String] = []
    private var sent: [NotificationReply] = []
    private var followedUp: [String] = []
    private let suite = "NotificationReplyTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        store = NotificationReplyStore(defaults: defaults)
        notices = []
        removedNotices = []
        sent = []
        followedUp = []
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func sender(
        timeout: TimeInterval = 5,
        wasSent: Bool? = nil,
        send: @escaping () async throws -> Void = {}
    ) -> NotificationReplySender {
        NotificationReplySender(store: store, timeout: timeout, actions: .init(
            newMessageId: { _ in "m1" },
            send: { reply in
                // Saved before anything can go wrong.
                XCTAssertEqual(self.store.all, [reply])
                try await send()
                self.sent.append(reply)
            },
            wasSent: { _ in wasSent },
            afterSending: { self.followedUp.append($0.id) },
            showNotice: { _, _, _, notice in self.notices.append(notice) },
            removeNotice: { self.removedNotices.append($0) }
        ))
    }

    func testSentReplyIsForgotten() async {
        await sender().send("  On my way \n", chatId: "c1", uid: "me")
        XCTAssertEqual(sent, [NotificationReply(id: "m1", chatId: "c1", uid: "me", text: "On my way")])
        XCTAssertEqual(followedUp, ["m1"])
        XCTAssertEqual(store.all, [])
        XCTAssertEqual(notices, [])
    }

    func testBlankReplyIsIgnored() async {
        await sender().send(" \n", chatId: "c1", uid: "me")
        XCTAssertEqual(sent, [])
        XCTAssertEqual(notices, [])
    }

    func testRefusedReplyIsKeptForItsChat() async {
        let sender = sender { throw Refused() }
        let posted = expectation(forNotification: .notificationReplyFailed, object: nil)
        await sender.send("Hi", chatId: "c1", uid: "me")
        await fulfillment(of: [posted], timeout: 1)
        XCTAssertEqual(notices, [.failed])
        XCTAssertEqual(sender.failedReplies(chatId: "c1", uid: "me").map(\.text), ["Hi"])
        XCTAssertEqual(sender.failedReplies(chatId: "c2", uid: "me"), [])
        XCTAssertEqual(sender.failedReplies(chatId: "c1", uid: "other"), [])

        sender.forget(ids: ["m1"])
        XCTAssertEqual(store.all, [])
        XCTAssertEqual(removedNotices, ["m1"])
    }

    func testOfflineReplyTellsThePersonThenSendsLater() async throws {
        var goOnline: CheckedContinuation<Void, Never>?
        let sender = sender(timeout: 0.05) { await withCheckedContinuation { goOnline = $0 } }
        await sender.send("Hi", chatId: "c1", uid: "me")
        XCTAssertEqual(notices, [.waiting])
        XCTAssertEqual(store.all.map(\.state), [.sending])

        // Still being sent, so opening the app leaves it alone.
        await sender.reconcile(uid: "me")
        XCTAssertEqual(store.all.count, 1)

        try XCTUnwrap(goOnline).resume()
        for _ in 0..<100 where !store.all.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.all, [])
        XCTAssertEqual(removedNotices, ["m1"])
        // Too late to say the chat was read.
        XCTAssertEqual(followedUp, [])
    }

    func testSignedOutReplyIsShownInTheNotice() async {
        await sender().send("Hi", chatId: "c1", uid: nil)
        XCTAssertEqual(notices, [.unavailable])
        XCTAssertEqual(store.all, [])
        XCTAssertTrue(NotificationReplyNotice.unavailable.body(text: "Hi").contains("Hi"))
    }

    func testReconcileAfterTheAppWasClosed() async {
        let left = NotificationReply(id: "m1", chatId: "c1", uid: "me", text: "Hi")
        store.save(left)

        await sender(wasSent: nil).reconcile(uid: "me")
        await sender(wasSent: false).reconcile(uid: "other")
        XCTAssertEqual(store.all, [left])

        await sender(wasSent: false).reconcile(uid: "me")
        XCTAssertEqual(store.all.map(\.state), [.failed])
        XCTAssertEqual(notices, [.failed])

        store.save(left)
        await sender(wasSent: true).reconcile(uid: "me")
        XCTAssertEqual(store.all, [])
    }

    func testSignOutForgetsReplies() {
        store.save(NotificationReply(id: "m1", chatId: "c1", uid: "me", text: "Hi", state: .failed))
        sender().forgetAll()
        XCTAssertEqual(store.all, [])
        XCTAssertEqual(removedNotices, ["m1"])
    }
}
