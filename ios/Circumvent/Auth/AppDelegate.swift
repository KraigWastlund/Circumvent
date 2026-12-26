import UIKit
import FirebaseAuth
import FirebaseCore
import FirebaseMessaging
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        FirebaseBootstrap.configure()
        PushNotificationService.shared.configure()
        WatchBridge.shared.activate()
        application.registerForRemoteNotifications()
        if let chatId = NotificationRouting.chatId(from: launchOptions?[.remoteNotification] as? [AnyHashable: Any] ?? [:]) {
            PushNotificationService.shared.onOpenChat?(chatId)
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Auth.auth().setAPNSToken(deviceToken, type: .unknown)
        Messaging.messaging().apnsToken = deviceToken
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        if Auth.auth().canHandleNotification(userInfo) {
            completionHandler(.noData)
            return
        }
        // While the app is open, its chat list knows better than the push.
        guard application.applicationState != .active, let count = NotificationRouting.badge(from: userInfo) else {
            completionHandler(.noData)
            return
        }
        Task {
            await WatchBridge.shared.deliverUnread(count)
            completionHandler(.newData)
        }
    }

    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        Auth.auth().canHandle(url)
    }
}
