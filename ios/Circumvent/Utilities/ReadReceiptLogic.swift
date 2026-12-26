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

    /// Whether opening the chat has something to save. A chat that was read already, or where
    /// `currentUid` wrote last, has nothing, and every write costs a read per member.
    ///
    /// Two exceptions: the first visit is always saved, because the Unread line needs a time to
    /// start from. And a loaded message of someone else that is newer than the last visit counts
    /// also when `currentUid` wrote right after it; otherwise its sender would never see "Read".
    static func needsMarkRead(chat: Chat, messages: [Message], currentUid: String) -> Bool {
        guard let readAt = chat.lastReadAt[currentUid] else { return true }
        if isMarkedUnread(chat: chat, currentUid: currentUid) { return true }
        if let lastMessageAt = chat.lastMessageAt, lastMessageAt > readAt, chat.lastMessageSenderId != currentUid {
            return true
        }
        return messages.contains { canBeUnread($0, currentUid: currentUid) && $0.createdAt > readAt }
    }

    /// "Kraig added Logan" doesn't make a chat unread.
    static func canBeUnread(_ message: Message, currentUid: String) -> Bool {
        canBeUnread(senderId: message.senderId, type: message.type, currentUid: currentUid)
    }

    static func canBeUnread(senderId: String, type: MessageType, currentUid: String) -> Bool {
        senderId != currentUid && !type.isSystem
    }

    /// Messages after this are new to `currentUid`; nil when all of them are. A chat that came
    /// back after they deleted it from their list starts there.
    static func unreadStart(chat: Chat, currentUid: String) -> Date? {
        [chat.lastReadAt[currentUid], chat.hiddenAt[currentUid]].compactMap { $0 }.max()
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

    /// The members who played a voice message, in the same order as the readers.
    static func players(of message: Message, chat: Chat) -> [String] {
        chat.memberIds.filter { $0 != message.senderId && message.playedAt[$0] != nil }
    }

    /// `messages` without who played them, except where that shows: on the latest outgoing one.
    /// For telling whether something visible changed.
    static func withVisiblePlays(_ messages: [Message], currentUid: String) -> [Message] {
        guard messages.contains(where: { !$0.playedAt.isEmpty }) else { return messages }
        let latestId = latestOutgoing(in: messages, currentUid: currentUid)?.id
        return messages.map { message in
            guard message.id != latestId, !message.playedAt.isEmpty else { return message }
            var message = message
            message.playedAt = [:]
            return message
        }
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

    /// "Read by Brenda" for text. Photos, videos and GIFs without text say "Seen by Brenda", and so
    /// does a voice message until someone listened to it; from then on it says "Played by Brenda".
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
        let players = message.isVoice ? players(of: message, chat: chat) : []
        // Before "Delivered": the read marker can arrive after the play, or not at all.
        if !players.isEmpty {
            return receiptText("Played", uids: players, chat: chat, names: names)
        }
        if status == .delivered {
            return "Delivered"
        }
        return receiptText(
            message.isVoice || message.isMediaOnly ? "Seen" : "Read",
            uids: readersOfLatestOutgoing(messages: messages, chat: chat, currentUid: currentUid),
            chat: chat,
            names: names
        )
    }

    private static func receiptText(_ verb: String, uids: [String], chat: Chat, names: [String: String]) -> String {
        guard chat.isGroup else { return verb }
        let known = uids.compactMap { names[$0] }.filter { !$0.isEmpty }
        return known.isEmpty ? verb : "\(verb) by \(known.joined(separator: ", "))"
    }
}

/// Decides when an open chat has to be marked read. Several things ask at the same moment (the
/// chat opens, its messages load, its document changes), and only the first of them gets a yes.
/// A class, so that changing it doesn't update the thread.
final class ReadMarker {
    /// What a write marks as read: the newest message of someone else, and a Mark as Unread.
    struct Mark: Equatable {
        var upTo: Date?
        var markedUnreadAt: Date?
    }

    private var latest: Mark?

    /// What to mark read now, or nil when nothing has to be written.
    func next(chat: Chat, messages: [Message], currentUid: String) -> Mark? {
        guard ReadReceiptLogic.needsMarkRead(chat: chat, messages: messages, currentUid: currentUid) else { return nil }
        let fromChat = chat.lastMessageSenderId == currentUid ? nil : chat.lastMessageAt
        let fromMessages = messages.last { ReadReceiptLogic.canBeUnread($0, currentUid: currentUid) }?.createdAt
        let mark = Mark(
            upTo: [fromChat, fromMessages].compactMap { $0 }.max(),
            markedUnreadAt: chat.markedUnreadAt[currentUid]
        )
        guard mark != latest else { return nil }
        latest = mark
        return mark
    }

    /// Saving `mark` failed, so the next time counts again.
    func failed(_ mark: Mark) {
        if latest == mark { latest = nil }
    }
}
