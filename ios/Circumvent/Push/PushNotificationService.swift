import Foundation
import Intents
import UIKit
import UserNotifications
import FirebaseAuth
import FirebaseMessaging

final class ActiveChatTracker {
    static let shared = ActiveChatTracker()
    var viewingChatId: String?
    private init() {}
}

final class PushNotificationService: NSObject, UNUserNotificationCenterDelegate, MessagingDelegate {
    static let shared = PushNotificationService()

    private let users = UserRepository()
    private let deviceIdKey = "circumvent.deviceId"
    var onOpenChat: ((String) -> Void)?

    /// iOS shows at most four buttons, and Reply is the first.
    static let reactions: [Tapback] = [.heart, .thumbsUp, .laugh]

    private override init() {
        super.init()
    }

    var deviceId: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIdKey), !existing.isEmpty {
            return existing
        }
        let created = "ios-\(UUID().uuidString)"
        UserDefaults.standard.set(created, forKey: deviceIdKey)
        return created
    }

    func configure() {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(
                identifier: NotificationRouting.messageCategory,
                actions: [
                    // Unlocking first, so nobody else can answer from the lock screen.
                    UNTextInputNotificationAction(
                        identifier: NotificationRouting.replyAction,
                        title: "Reply",
                        options: [.authenticationRequired],
                        textInputButtonTitle: "Send",
                        textInputPlaceholder: "Yak"
                    )
                ] + Self.reactions.map {
                    // Also the buttons on Apple Watch, where iOS hands them to this app.
                    UNNotificationAction(
                        identifier: NotificationRouting.reactionAction($0.emoji),
                        title: $0.emoji,
                        options: [.authenticationRequired]
                    )
                },
                intentIdentifiers: []
            )
        ])
        Messaging.messaging().delegate = self
    }

    func registerAfterSignIn() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        refreshToken()
    }

    func refreshToken() {
        Messaging.messaging().token { [weak self] token, _ in
            guard let self, let token, let uid = Auth.auth().currentUser?.uid else { return }
            Task {
                try? await self.users.saveFcmToken(uid: uid, deviceId: self.deviceId, token: token)
            }
        }
    }

    func removeTokenForSignOut() async {
        forgetSenders()
        guard let uid = Auth.auth().currentUser?.uid else { return }
        try? await users.removeFcmToken(uid: uid, deviceId: deviceId)
        try? await Messaging.messaging().deleteToken()
    }

    /// Stops pushes to this device after the account, and the token stored in it, is gone.
    func deleteDeviceToken() async {
        forgetSenders()
        try? await Messaging.messaging().deleteToken()
    }

    /// iOS remembers who sent the messages the notification extension showed.
    private func forgetSenders() {
        INInteraction.deleteAll()
    }

    func updateBadge(count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(count)
        Task { @MainActor in WatchBridge.shared.unreadChanged(count) }
    }

    /// Takes a chat's notifications off the lock screen and out of Notification Center.
    func clearNotifications(openedChatId: String) {
        removeDelivered { NotificationRouting.isCleared($0.request.content.userInfo, byOpening: openedChatId) }
    }

    /// The same for messages already read, including on another device. `readAt` is when this
    /// person last read each chat.
    func clearReadNotifications(readAt: [String: Date]) {
        guard !readAt.isEmpty else { return }
        removeDelivered {
            NotificationRouting.isRead($0.request.content.userInfo, deliveredAt: $0.date, readAt: readAt)
        }
    }

    private func removeDelivered(where shouldRemove: @escaping (UNNotification) -> Bool) {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let ids = delivered.filter(shouldRemove).map(\.request.identifier)
            guard !ids.isEmpty else { return }
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, let uid = Auth.auth().currentUser?.uid else { return }
        Task {
            try? await users.saveFcmToken(uid: uid, deviceId: deviceId, token: fcmToken)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let userInfo = notification.request.content.userInfo
        let chatId = NotificationRouting.chatId(from: userInfo)
        // The open chat shows its new messages, but not its reminders.
        let isChatOpen = !NotificationRouting.isReminder(userInfo)
            && NotificationRouting.shouldSuppressForegroundBanner(
                viewingChatId: ActiveChatTracker.shared.viewingChatId,
                payloadChatId: chatId
            )
        // No .badge: while the app is open the chat list sets it, and the push's count may
        // be older than what was just read.
        var options: UNNotificationPresentationOptions = isChatOpen ? [] : [.banner]
        let playback = await foregroundPlayback(
            chatId: chatId,
            senderId: NotificationRouting.senderId(from: userInfo),
            pushSound: NotificationRouting.sound(from: userInfo),
            isChatOpen: isChatOpen
        )
        switch playback {
        case .silent: break
        case .notification: options.insert(.sound)
        case .inApp(let fileName): await InAppAlertSound.shared.play(fileName)
        }
        return options
    }

    /// Muted chats don't get here: the server sends them no push.
    @MainActor
    private func foregroundPlayback(
        chatId: String?,
        senderId: String?,
        pushSound: String?,
        isChatOpen: Bool
    ) -> ForegroundSound.Playback {
        guard let chatId, let senderId,
              let sound = AlertSoundLibrary.shared.foregroundSound(from: senderId, in: chatId)
        else { return isChatOpen ? .silent : .notification }
        return sound.playback(pushSound: pushSound, isChatOpen: isChatOpen)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let chatId = NotificationRouting.chatId(from: userInfo)
        if let reply = response as? UNTextInputNotificationResponse,
           reply.actionIdentifier == NotificationRouting.replyAction {
            await sendReply(reply.userText, chatId: chatId)
        } else if let emoji = NotificationRouting.reaction(fromAction: response.actionIdentifier) {
            await react(emoji, chatId: chatId, messageId: NotificationRouting.messageId(from: userInfo))
        } else if let chatId {
            await MainActor.run {
                onOpenChat?(chatId)
            }
        }
    }

    /// Keeps the app running in the background until the reply is sent or the person was told.
    @MainActor
    private func sendReply(_ text: String, chatId: String?) async {
        let task = BackgroundTask(name: "Notification reply")
        await NotificationReplySender.shared.send(text, chatId: chatId, uid: Auth.auth().currentUser?.uid)
        task.end()
    }

    /// Like a reply, a reaction means that the chat was read.
    @MainActor
    private func react(_ emoji: String, chatId: String?, messageId: String?) async {
        let task = BackgroundTask(name: "Notification reaction")
        defer { task.end() }
        guard let chatId, let messageId, let tapback = Tapback(rawValue: emoji),
              let uid = Auth.auth().currentUser?.uid,
              await MessageReactionSender.set(tapback, chatId: chatId, messageId: messageId, uid: uid)
        else {
            let content = UNMutableNotificationContent()
            content.title = "Reaction not saved"
            content.body = "Open the chat to try again."
            if let chatId { content.userInfo = [NotificationRouting.chatIdKey: chatId] }
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            )
            return
        }
        await NotificationReplySender.markRead(chatId: chatId, uid: uid)
    }
}

/// Background time from iOS, given back by `end` or when it runs out.
@MainActor
final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
