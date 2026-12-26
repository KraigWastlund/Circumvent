import Foundation

/// Turns chats and messages into what the Apple Watch app shows. Pure logic, so it can be tested.
enum WatchPayloads {
    static let reactionChoices = 6

    static func snapshot(
        uid: String, chats: [Chat], own: UserProfile?, profiles: [String: PublicProfile], at date: Date = Date()
    ) -> WatchSnapshot {
        let listed = chats.filter { !$0.isHidden(for: uid) }.prefix(WatchLink.maxChats)
        return WatchSnapshot(
            uid: uid,
            chats: listed.map { chat(for: $0, uid: uid, profiles: profiles) },
            unreadCount: ReadReceiptLogic.badgeCount(chats: chats, currentUid: uid),
            reactions: TapbackLogic.quickPicks(counts: own?.reactionCounts ?? [:]).prefix(reactionChoices).map(\.emoji),
            madeAt: date
        )
    }

    private static func chat(for chat: Chat, uid: String, profiles: [String: PublicProfile]) -> WatchChat {
        let title = ChatIdentity.displayTitle(for: chat, currentUid: uid, profiles: profiles)
        let other = chat.isGroup ? nil : ChatIdentity.otherMemberId(in: chat, currentUid: uid)
        var preview = chat.lastMessageText ?? ""
        if preview.isEmpty {
            preview = "No messages yet"
        } else if let sender = ChatListRowLogic.senderLabel(for: chat, currentUid: uid, profiles: profiles) {
            preview = "\(sender): \(preview)"
        }
        return WatchChat(
            id: chat.id,
            title: title,
            preview: WatchLink.shortened(preview, to: WatchLink.maxPreviewLength),
            date: chat.lastMessageAt ?? chat.updatedAt,
            isUnread: ReadReceiptLogic.isUnread(chat: chat, currentUid: uid),
            isMuted: chat.isMuted(by: uid),
            isGroup: chat.isGroup,
            initials: AvatarPalette.initials(from: title),
            colorHex: other.flatMap { profiles[$0]?.avatarColor } ?? AvatarPalette.colors[0]
        )
    }

    static func thread(
        chat: Chat, messages: [Message], uid: String, profiles: [String: PublicProfile], at date: Date = Date()
    ) -> WatchThread {
        WatchThread(
            chatId: chat.id,
            messages: messages.suffix(WatchLink.maxMessages).map {
                message(for: $0, chat: chat, uid: uid, profiles: profiles)
            },
            madeAt: date
        ).fitted()
    }

    private static func message(
        for message: Message, chat: Chat, uid: String, profiles: [String: PublicProfile]
    ) -> WatchMessage {
        let isMine = message.senderId == uid
        let showsSender = chat.isGroup && !isMine && !message.isSystem
        return WatchMessage(
            id: message.id,
            senderName: showsSender
                ? ChatDisplayName.name(for: message.senderId, in: chat, profile: profiles[message.senderId]) : nil,
            isMine: isMine && !message.isSystem,
            isSystem: message.isSystem,
            canReact: !message.isSystem && !message.isDeleted && !message.isSending,
            text: WatchLink.shortened(MessageHelpers.previewText(for: message), to: WatchLink.maxTextLength),
            date: message.createdAt,
            hasImage: hasImage(message),
            reactions: TapbackLogic.aggregates(from: message.tapbacks, currentUid: uid).map {
                WatchReaction(emoji: $0.tapback.emoji, count: $0.count, isMine: $0.includesCurrentUser)
            },
            status: message.isSending && isMine ? .sending : nil
        )
    }

    static func hasImage(_ message: Message) -> Bool {
        message.isGif || (message.isMedia && message.previewImagePath != nil)
    }
}
