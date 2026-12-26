import SwiftUI
import UserNotifications
import WatchKit

/// How a message notification looks once the wrist stays up. The buttons under it, Reply and the
/// reactions, come from the iPhone app's notification category.
final class MessageNotificationController: WKUserNotificationHostingController<MessageNotificationView> {
    private var title = ""
    private var message = ""
    private var colorHex: String?

    override var body: MessageNotificationView {
        MessageNotificationView(title: title, message: message, colorHex: colorHex)
    }

    override func didReceive(_ notification: UNNotification) {
        let content = notification.request.content
        title = content.title
        message = content.body
        colorHex = content.userInfo["senderColor"] as? String
        if let count = NotificationRouting.badge(from: content.userInfo) {
            WatchStore.shared.showUnread(.init(count: count, madeAt: notification.date))
        }
    }

    /// Offered next to dictation, Scribble and emoji after tapping Reply.
    override func suggestionsForResponseToAction(
        withIdentifier identifier: String, for notification: UNNotification, inputLanguage: String
    ) -> [String] {
        QuickReplies.all
    }
}

struct MessageNotificationView: View {
    let title: String
    let message: String
    /// Set for one-to-one messages.
    let colorHex: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let colorHex {
                    WatchInitials(text: title.first.map { String($0).uppercased() } ?? "?", colorHex: colorHex)
                }
                Text(title).font(.headline)
            }
            Text(message).font(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
