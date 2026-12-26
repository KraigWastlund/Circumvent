import Foundation
import UserNotifications

extension Notification.Name {
    /// A reply was refused; its chat may be on screen and can take the text back.
    static let notificationReplyFailed = Notification.Name("circumvent.notificationReplyFailed")
}

/// Sends replies typed into notifications, often with the app only running in the background.
///
/// Each reply is saved first and forgotten once the server has it. Offline, Firestore keeps the
/// message and sends it later, maybe after the app was closed and nothing is waiting for the
/// answer any more. `reconcile` finds out how those ended the next time the app opens.
@MainActor
final class NotificationReplySender {
    static let shared = NotificationReplySender(actions: .live)

    struct Actions {
        var newMessageId: (_ chatId: String) -> String
        /// Returns once the server has the message, so not while offline.
        var send: (NotificationReply) async throws -> Void
        /// Whether the server has the message; nil when that can't be found out now.
        var wasSent: (NotificationReply) async -> Bool?
        /// After a reply that went out right away.
        var afterSending: (NotificationReply) async -> Void
        var showNotice: (_ id: String, _ chatId: String?, _ text: String, NotificationReplyNotice) -> Void
        var removeNotice: (_ id: String) -> Void
    }

    enum Outcome: Equatable {
        case sent
        /// No connection. Goes out later.
        case waiting
        case failed
        /// Signed out, or nothing to send.
        case unavailable
    }

    private let store: NotificationReplyStore
    private let actions: Actions
    /// iOS gives about 30 seconds in the background to handle a notification action.
    private let timeout: TimeInterval
    /// Replies some running task will deal with.
    private var inProgress: Set<String> = []

    init(store: NotificationReplyStore = NotificationReplyStore(), timeout: TimeInterval = 20, actions: Actions) {
        self.store = store
        self.timeout = timeout
        self.actions = actions
    }

    /// Returns when the reply was sent or refused, or after `timeout`, having told the person
    /// if it isn't sent.
    /// - Parameter messageId: For a message from the watch, which already has an ID.
    @discardableResult
    func send(_ typed: String, chatId: String?, uid: String?, messageId: String? = nil) async -> Outcome {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unavailable }
        guard let chatId, let uid else {
            actions.showNotice(UUID().uuidString, chatId, text, .unavailable)
            return .unavailable
        }
        let reply = NotificationReply(
            id: messageId ?? actions.newMessageId(chatId), chatId: chatId, uid: uid, text: text
        )
        store.save(reply)
        inProgress.insert(reply.id)

        let deadline = Date().addingTimeInterval(timeout)
        let wait = Wait()
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            wait.finish()
        }
        // Not cancelled at the timeout: if the app keeps running, this still learns the outcome.
        Task {
            await deliver(reply, deadline: deadline)
            wait.finish()
        }
        await wait.value()
        timer.cancel()
        if inProgress.contains(reply.id) {
            actions.showNotice(reply.id, chatId, text, .waiting)
            return .waiting
        }
        return store.all.contains { $0.id == reply.id && $0.state == .failed } ? .failed : .sent
    }

    private func deliver(_ reply: NotificationReply, deadline: Date) async {
        do {
            try await actions.send(reply)
            finish(reply, sent: true)
            if Date() < deadline { await actions.afterSending(reply) }
        } catch {
            finish(reply, sent: false)
        }
    }

    /// Settles replies left over from an earlier run of the app.
    func reconcile(uid: String) async {
        let left = store.all.filter { $0.uid == uid && $0.state == .sending && !inProgress.contains($0.id) }
        inProgress.formUnion(left.map(\.id))
        for reply in left {
            if let sent = await actions.wasSent(reply) {
                finish(reply, sent: sent)
            } else {
                inProgress.remove(reply.id)
            }
        }
    }

    private func finish(_ reply: NotificationReply, sent: Bool) {
        inProgress.remove(reply.id)
        // Gone when the person signed out in the meantime.
        guard store.all.contains(where: { $0.id == reply.id }) else { return }
        if sent {
            store.remove(ids: [reply.id])
            actions.removeNotice(reply.id)
        } else {
            var failed = reply
            failed.state = .failed
            store.save(failed)
            actions.showNotice(reply.id, reply.chatId, reply.text, .failed)
            NotificationCenter.default.post(name: .notificationReplyFailed, object: nil)
        }
    }

    func failedReplies(chatId: String, uid: String) -> [NotificationReply] {
        store.all.filter { $0.chatId == chatId && $0.uid == uid && $0.state == .failed }
    }

    /// The person sent or deleted the text that was put back in the message box.
    func forget(ids: Set<String>) {
        store.remove(ids: ids)
        ids.forEach(actions.removeNotice)
    }

    /// On sign-out.
    func forgetAll() {
        let ids = store.all.map(\.id)
        store.removeAll()
        ids.forEach(actions.removeNotice)
    }
}

/// Lets one caller wait for whichever of several tasks finishes first.
@MainActor
final class Wait {
    private var isFinished = false
    private var continuation: CheckedContinuation<Void, Never>?

    func value() async {
        if isFinished { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func finish() {
        isFinished = true
        continuation?.resume()
        continuation = nil
    }
}

extension NotificationReplySender {
    /// Whoever answers or reacts has read the chat. The badge still has the push's count.
    static func markRead(chatId: String, uid: String) async {
        let chats = ChatRepository()
        try? await chats.markRead(chatId: chatId, uid: uid)
        guard let list = try? await chats.fetchChats(uid: uid) else { return }
        PushNotificationService.shared.updateBadge(count: ReadReceiptLogic.badgeCount(chats: list, currentUid: uid))
        PushNotificationService.shared.clearReadNotifications(
            readAt: ReadReceiptLogic.readTimes(chats: list, currentUid: uid)
        )
    }
}

extension NotificationReplySender.Actions {
    static var live: Self {
        let chats = ChatRepository()
        return Self(
            newMessageId: { chats.newMessageId(chatId: $0) },
            send: { reply in
                try await chats.sendText(
                    chatId: reply.chatId, senderId: reply.uid, text: RichText(reply.text), messageId: reply.id
                )
            },
            wasSent: { await chats.wasMessageSent(chatId: $0.chatId, messageId: $0.id) },
            afterSending: { reply in
                await NotificationReplySender.markRead(chatId: reply.chatId, uid: reply.uid)
            },
            showNotice: { id, chatId, text, notice in
                let content = UNMutableNotificationContent()
                content.title = notice.title
                content.body = notice.body(text: text)
                content.sound = .default
                if let chatId { content.userInfo = [NotificationRouting.chatIdKey: chatId] }
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: noticeId(id), content: content, trigger: nil)
                )
            },
            removeNotice: { id in
                let center = UNUserNotificationCenter.current()
                center.removePendingNotificationRequests(withIdentifiers: [noticeId(id)])
                center.removeDeliveredNotifications(withIdentifiers: [noticeId(id)])
            }
        )
    }

    private static func noticeId(_ replyId: String) -> String { "reply-\(replyId)" }
}
