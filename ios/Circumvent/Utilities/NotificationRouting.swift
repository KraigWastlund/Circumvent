import Foundation

enum NotificationRouting {
    static let chatIdKey = "chatId"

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

    static func shouldSuppressForegroundBanner(viewingChatId: String?, payloadChatId: String?) -> Bool {
        guard let viewingChatId, let payloadChatId, !viewingChatId.isEmpty, !payloadChatId.isEmpty else {
            return false
        }
        return viewingChatId == payloadChatId
    }
}
