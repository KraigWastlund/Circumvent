package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType

enum class DeliveryStatus {
    /** The server doesn't have it yet. */
    SENDING,
    DELIVERED,
    READ,
}

/** The messages in a chat after someone last read it; all of them when they never did. */
data class UnreadSpan(val chatId: String, val readAtEpochMs: Long?)

object ReadReceiptLogic {
    /** More unread messages than this show as "99+". */
    const val MAX_UNREAD_COUNT = 99

    /** Someone else wrote since [currentUid] read the chat, or they marked it unread. The same rule as in push.ts. */
    fun isUnread(chat: Chat, currentUid: String): Boolean {
        val lastMessageAt = chat.lastMessageAtEpochMs ?: return false
        // Nobody could find it in the list to read it.
        if (chat.isHiddenFor(currentUid)) return false
        val readAt = chat.lastReadAtEpochMs[currentUid]
        // Also with an own last message. Reading the chat again ends it.
        val markedAt = chat.markedUnreadAtEpochMs[currentUid]
        if (markedAt != null && (readAt == null || markedAt > readAt)) return true
        if (chat.lastMessageSenderId == currentUid) return false
        if (readAt == null) return true
        return lastMessageAt > readAt
    }

    /** Where to count the unread messages of [chat]. Null when it is read, or only marked as unread. */
    fun unreadSpan(chat: Chat, currentUid: String): UnreadSpan? {
        if (!isUnread(chat, currentUid) || chat.lastMessageSenderId == currentUid) return null
        val readAt = chat.lastReadAtEpochMs[currentUid]
        val lastMessageAt = chat.lastMessageAtEpochMs
        if (readAt != null && lastMessageAt != null && lastMessageAt <= readAt) return null
        return UnreadSpan(chat.id, readAt)
    }

    /**
     * How many of [messages], oldest first, are unread. As with the Unread line, whoever wrote
     * something had read what was above it.
     */
    fun unreadCount(messages: List<Message>, readAtEpochMs: Long?, currentUid: String): Int =
        messages.takeLastWhile { it.senderId != currentUid }
            .count { canBeUnread(it, currentUid) && (readAtEpochMs == null || it.createdAtEpochMs > readAtEpochMs) }

    /** The text of the badge for [count] unread messages. */
    fun unreadBadgeText(count: Int): String = if (count > MAX_UNREAD_COUNT) "$MAX_UNREAD_COUNT+" else count.toString()

    /** What TalkBack says for that badge; without a count it is a dot. */
    fun unreadBadgeLabel(count: Int): String = when {
        count <= 0 -> "Unread"
        count == 1 -> "1 unread message"
        count > MAX_UNREAD_COUNT -> "More than $MAX_UNREAD_COUNT unread messages"
        else -> "$count unread messages"
    }

    /**
     * Whether opening the chat has something to save. A chat that was read already, or where
     * [currentUid] wrote last, has nothing, and every write costs a read per member.
     *
     * Two exceptions: the first visit is always saved, because the Unread line needs a time to
     * start from. And a loaded message of someone else that is newer than the last visit counts
     * also when [currentUid] wrote right after it; otherwise its sender would never see "Read".
     */
    fun needsMarkRead(chat: Chat, messages: List<Message>, currentUid: String): Boolean {
        val readAt = chat.lastReadAtEpochMs[currentUid] ?: return true
        val markedAt = chat.markedUnreadAtEpochMs[currentUid]
        if (markedAt != null && markedAt > readAt) return true
        val lastMessageAt = chat.lastMessageAtEpochMs
        if (lastMessageAt != null && lastMessageAt > readAt && chat.lastMessageSenderId != currentUid) return true
        return messages.any { canBeUnread(it, currentUid) && it.createdAtEpochMs > readAt }
    }

    /** "Kraig added Logan" doesn't make a chat unread. */
    fun canBeUnread(message: Message, currentUid: String): Boolean =
        message.senderId != currentUid && !message.type.isSystem

    /** The number on an open chat's Back button: the other unread chats, leaving out muted ones, as on iPhone. */
    fun otherUnreadCount(chats: List<Chat>, openChatId: String, currentUid: String): Int =
        chats.count { it.id != openChatId && !it.isMutedBy(currentUid) && isUnread(it, currentUid) }

    /** What TalkBack says for the Back button with that number. */
    fun backButtonLabel(otherUnread: Int): String = when (otherUnread) {
        0 -> "Back"
        1 -> "Back, 1 other chat with unread messages"
        else -> "Back, $otherUnread other chats with unread messages"
    }

    /**
     * The newest message the server has. Unsent ones show "Sending…" on their own, and deleted
     * ones have no status, so it moves to the one before.
     */
    fun latestOutgoing(messages: List<Message>, currentUid: String): Message? =
        messages.lastOrNull { it.senderId == currentUid && !it.isSending && !it.isDeleted }

    fun isLatestOutgoing(message: Message, messages: List<Message>, currentUid: String): Boolean =
        latestOutgoing(messages, currentUid)?.id == message.id

    fun readersOfLatestOutgoing(messages: List<Message>, chat: Chat, currentUid: String): List<String> {
        val latest = latestOutgoing(messages, currentUid) ?: return emptyList()
        return chat.memberIds.filter { uid ->
            uid != currentUid && (chat.lastReadAtEpochMs[uid] ?: Long.MIN_VALUE) >= latest.createdAtEpochMs
        }
    }

    /** The members who played the voice message [message], in the same order as the readers. */
    fun playersOf(message: Message, chat: Chat): List<String> =
        chat.memberIds.filter { it != message.senderId && it in message.playedAtEpochMs }

    /**
     * [messages] without who played them, except where that shows: on the latest outgoing one.
     * For telling whether something visible changed.
     */
    fun withVisiblePlays(messages: List<Message>, currentUid: String): List<Message> {
        if (messages.all { it.playedAtEpochMs.isEmpty() }) return messages
        val latestId = latestOutgoing(messages, currentUid)?.id
        return messages.map {
            if (it.id == latestId || it.playedAtEpochMs.isEmpty()) it else it.copy(playedAtEpochMs = emptyMap())
        }
    }

    fun deliveryStatus(
        message: Message,
        messages: List<Message>,
        chat: Chat,
        currentUid: String,
    ): DeliveryStatus? {
        if (message.isSending && message.senderId == currentUid) return DeliveryStatus.SENDING
        if (!isLatestOutgoing(message, messages, currentUid)) return null
        return if (readersOfLatestOutgoing(messages, chat, currentUid).isEmpty()) {
            DeliveryStatus.DELIVERED
        } else {
            DeliveryStatus.READ
        }
    }

    /**
     * "Read by Brenda", or for a voice message "Played by Brenda" once someone listened to it and
     * "Seen by Brenda" until then: having the chat open says nothing about hearing it.
     */
    fun statusText(
        message: Message,
        messages: List<Message>,
        chat: Chat,
        currentUid: String,
        names: Map<String, String>,
    ): String? {
        val status = deliveryStatus(message, messages, chat, currentUid) ?: return null
        if (status == DeliveryStatus.SENDING) return "Sending…"
        val players = if (message.type == MessageType.AUDIO) playersOf(message, chat) else emptyList()
        // Before "Delivered": the read marker can arrive after the play, or not at all.
        if (players.isNotEmpty()) return receiptText("Played", players, chat, names)
        if (status == DeliveryStatus.DELIVERED) return "Delivered"
        val verb = if (message.type == MessageType.AUDIO) "Seen" else "Read"
        return receiptText(verb, readersOfLatestOutgoing(messages, chat, currentUid), chat, names)
    }

    private fun receiptText(verb: String, uids: List<String>, chat: Chat, names: Map<String, String>): String {
        if (!chat.isGroup) return verb
        val known = uids.mapNotNull { names[it]?.trim()?.takeIf(String::isNotEmpty) }
        return if (known.isEmpty()) verb else "$verb by ${known.joinToString(", ")}"
    }
}
