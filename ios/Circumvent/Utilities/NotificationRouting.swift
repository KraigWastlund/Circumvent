import Foundation

enum NotificationRouting {
    static let chatIdKey = "chatId"
    /// Set on message pushes by firebase/functions/src/push.ts; adds the Reply action.
    static let messageCategory = "message"
    static let replyAction = "reply"

    static func chatId(from userInfo: [AnyHashable: Any]) -> String? {
        if let chatId = userInfo[chatIdKey] as? String, !chatId.isEmpty {
            return chatId
        }
        if let data = userInfo["data"] as? [AnyHashable: Any],
           let chatId = data[chatIdKey] as? String,
           !chatId.isEmpty {
            return chatId
        }
        return nil
    }

    /// A birthday or event reminder, not a message.
    static func isReminder(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo["type"] as? String == "eventReminder"
    }

    static func shouldSuppressForegroundBanner(viewingChatId: String?, payloadChatId: String?) -> Bool {
        guard let viewingChatId, let payloadChatId, !viewingChatId.isEmpty, !payloadChatId.isEmpty else {
            return false
        }
        return viewingChatId == payloadChatId
    }
}
