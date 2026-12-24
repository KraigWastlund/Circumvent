import Foundation

enum NotificationRouting {
    static let chatIdKey = "chatId"
    static let senderIdKey = "senderId"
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

    /// Who sent the message. Missing in pushes from before people had sounds.
    static func senderId(from userInfo: [AnyHashable: Any]) -> String? {
        guard let senderId = userInfo[senderIdKey] as? String, !senderId.isEmpty else { return nil }
        return senderId
    }

    /// The sound file the server picked, or "default".
    static func sound(from userInfo: [AnyHashable: Any]) -> String? {
        (userInfo["aps"] as? [AnyHashable: Any])?["sound"] as? String
    }

    /// A birthday or event reminder, not a message.
    static func isReminder(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo["type"] as? String == "eventReminder"
    }

    /// Whether opening `openedChatId` deals with a notification: everything about that chat
    /// except its reminders, which the chat itself doesn't show.
    static func isCleared(_ userInfo: [AnyHashable: Any], byOpening openedChatId: String) -> Bool {
        chatId(from: userInfo) == openedChatId && !isReminder(userInfo)
    }

    /// Whether a notification is for a message this person has read, maybe on another device.
    /// `readAt` is when they last read each chat. Notifications that aren't for a message, like
    /// a reply that wasn't sent, stay: reading the chat elsewhere doesn't deal with those.
    static func isRead(_ userInfo: [AnyHashable: Any], deliveredAt: Date, readAt: [String: Date]) -> Bool {
        guard let messageId = userInfo["messageId"] as? String, !messageId.isEmpty,
              let chatId = chatId(from: userInfo), let chatReadAt = readAt[chatId]
        else { return false }
        return deliveredAt <= chatReadAt
    }

    static func shouldSuppressForegroundBanner(viewingChatId: String?, payloadChatId: String?) -> Bool {
        guard let viewingChatId, let payloadChatId, !viewingChatId.isEmpty, !payloadChatId.isEmpty else {
            return false
        }
        return viewingChatId == payloadChatId
    }
}
