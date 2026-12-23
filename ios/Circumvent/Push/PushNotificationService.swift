import Foundation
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
        guard let uid = Auth.auth().currentUser?.uid else { return }
        try? await users.removeFcmToken(uid: uid, deviceId: deviceId)
        try? await Messaging.messaging().deleteToken()
    }

    /// Stops pushes to this device after the account, and the token stored in it, is gone.
    func deleteDeviceToken() async {
        try? await Messaging.messaging().deleteToken()
    }

    func updateBadge(count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(count)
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
        if !NotificationRouting.isReminder(userInfo), NotificationRouting.shouldSuppressForegroundBanner(
            viewingChatId: ActiveChatTracker.shared.viewingChatId,
            payloadChatId: chatId
        ) {
            return []
        }
        // No .badge: while the app is open the chat list sets it, and the push's count may
        // be older than what was just read.
        return [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        if let chatId = NotificationRouting.chatId(from: response.notification.request.content.userInfo) {
            await MainActor.run {
                onOpenChat?(chatId)
            }
        }
    }
}
