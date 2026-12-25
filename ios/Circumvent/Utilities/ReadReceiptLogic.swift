import Foundation

enum DeliveryStatus: Equatable {
    /// The server does not have it yet.
    case sending
    case delivered
    case read
}

enum ReadReceiptLogic {
    static func isUnread(chat: Chat, currentUid: String) -> Bool {
        guard let lastMessageAt = chat.lastMessageAt else { return false }
        // Nobody could find it in the list to read it.
        if chat.isHidden(for: currentUid) { return false }
        if isMarkedUnread(chat: chat, currentUid: currentUid) { return true }
        if chat.lastMessageSenderId == currentUid { return false }
        guard let readAt = chat.lastReadAt[currentUid] else { return true }
        return lastMessageAt > readAt
    }

    /// They chose Mark as Unread after they last read the chat, so reading it ends this.
    private static func isMarkedUnread(chat: Chat, currentUid: String) -> Bool {
        guard let markedAt = chat.markedUnreadAt[currentUid] else { return false }
        guard let readAt = chat.lastReadAt[currentUid] else { return true }
        return markedAt > readAt
    }

    /// The app icon badge: unread chats, leaving out muted ones. Keep in step with
    /// `unreadChatCount` in firebase/functions/src/push.ts, which sets it from a push.
    static func badgeCount(chats: [Chat], currentUid: String) -> Int {
        chats.filter { !$0.isMuted(by: currentUid) && isUnread(chat: $0, currentUid: currentUid) }.count
    }

    /// The number on an open chat's back button: like the app icon badge, without that chat.
    static func otherUnreadCount(chats: [Chat], openChatId: String, currentUid: String) -> Int {
        badgeCount(chats: chats.filter { $0.id != openChatId }, currentUid: currentUid)
    }

    /// What VoiceOver says for the back button with that number.
    static func backButtonLabel(otherUnread count: Int) -> String {
        "Back, \(count) other \(count == 1 ? "chat" : "chats") with unread messages"
    }

    /// When this person last read each chat, by chat id.
    static func readTimes(chats: [Chat], currentUid: String) -> [String: Date] {
        chats.reduce(into: [:]) { $0[$1.id] = $1.lastReadAt[currentUid] }
    }

    static func readers(
        of message: Message,
        chat: Chat,
        currentUid: String
    ) -> [String] {
        chat.memberIds.filter { uid in
            guard uid != message.senderId, uid != currentUid || message.senderId != currentUid else { return false }
            guard uid != message.senderId else { return false }
            guard let readAt = chat.lastReadAt[uid] else { return false }
            return readAt >= message.createdAt
        }
    }

    static func readersOfLatestOutgoing(
        messages: [Message],
        chat: Chat,
        currentUid: String
    ) -> [String] {
        guard let latest = latestOutgoing(in: messages, currentUid: currentUid) else { return [] }
        return chat.memberIds.filter { uid in
            guard uid != currentUid else { return false }
            guard let readAt = chat.lastReadAt[uid] else { return false }
            return readAt >= latest.createdAt
        }
    }

    static func latestOutgoing(in messages: [Message], currentUid: String) -> Message? {
        // Deleted messages never show Delivered / Read; the status moves to the
        // latest live outgoing message instead. Unsent ones show Sending… on their own.
        messages.last { $0.senderId == currentUid && !$0.isDeleted && !$0.isSending }
    }

    static func isLatestOutgoing(_ message: Message, in messages: [Message], currentUid: String) -> Bool {
        latestOutgoing(in: messages, currentUid: currentUid)?.id == message.id
    }

    static func deliveryStatus(
        for message: Message,
        messages: [Message],
        chat: Chat,
        currentUid: String
    ) -> DeliveryStatus? {
        if message.isSending, message.senderId == currentUid, !message.isDeleted { return .sending }
        guard isLatestOutgoing(message, in: messages, currentUid: currentUid) else { return nil }
        return readersOfLatestOutgoing(messages: messages, chat: chat, currentUid: currentUid).isEmpty ? .delivered : .read
    }

    static func statusText(
        for message: Message,
        messages: [Message],
        chat: Chat,
        currentUid: String,
        names: [String: String]
    ) -> String? {
        guard let status = deliveryStatus(for: message, messages: messages, chat: chat, currentUid: currentUid) else {
            return nil
        }
        if status == .sending {
            return "Sending…"
        }
        if status == .delivered {
            return "Delivered"
        }
        if !chat.isGroup {
            return "Read"
        }
        let readerNames = readersOfLatestOutgoing(messages: messages, chat: chat, currentUid: currentUid)
            .compactMap { names[$0] }
            .filter { !$0.isEmpty }
        if readerNames.isEmpty {
            return "Read"
        }
        return "Read by \(readerNames.joined(separator: ", "))"
    }
}
