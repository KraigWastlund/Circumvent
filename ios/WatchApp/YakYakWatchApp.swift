import SwiftUI
import UserNotifications
import WatchKit

@main
struct YakYakWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            WatchChatsView()
                .environment(WatchStore.shared)
        }
        WKNotificationScene(
            controller: MessageNotificationController.self, category: NotificationRouting.messageCategory
        )
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
        WatchStore.shared.activate()
    }

    /// The iPhone sent something while the app wasn't open, such as a new unread count.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let task = task as? WKWatchConnectivityRefreshBackgroundTask {
                WatchStore.shared.finishWhenDelivered(task)
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    /// Reply and the reactions are handled by the iPhone app, which the push was sent to. Only
    /// opening a notification comes here.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let chatId = NotificationRouting.chatId(from: response.notification.request.content.userInfo)
        else { return }
        WatchStore.shared.open(chatId: chatId)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let userInfo = notification.request.content.userInfo
        let openChatId = WatchStore.shared.path.last
        let isOpen = !NotificationRouting.isReminder(userInfo) && NotificationRouting.shouldSuppressForegroundBanner(
            viewingChatId: openChatId, payloadChatId: NotificationRouting.chatId(from: userInfo)
        )
        return isOpen ? [] : [.banner, .sound]
    }
}
