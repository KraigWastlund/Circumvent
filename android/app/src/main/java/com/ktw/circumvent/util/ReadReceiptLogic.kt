package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message

enum class DeliveryStatus {
    /** The server doesn't have it yet. */
    SENDING,
    DELIVERED,
    READ,
}

object ReadReceiptLogic {
    fun isUnread(chat: Chat, currentUid: String): Boolean {
        val lastMessageAt = chat.lastMessageAtEpochMs ?: return false
        if (chat.lastMessageSenderId == currentUid) return false
        val readAt = chat.lastReadAtEpochMs[currentUid] ?: return true
        return lastMessageAt > readAt
    }

    fun unreadChatCount(chats: List<Chat>, currentUid: String): Int =
        chats.count { isUnread(it, currentUid) }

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

    fun statusText(
        message: Message,
        messages: List<Message>,
        chat: Chat,
        currentUid: String,
        names: Map<String, String>,
    ): String? {
        val status = deliveryStatus(message, messages, chat, currentUid) ?: return null
        if (status == DeliveryStatus.SENDING) return "Sending…"
        if (status == DeliveryStatus.DELIVERED) return "Delivered"
        if (!chat.isGroup) return "Read"
        val readerNames = readersOfLatestOutgoing(messages, chat, currentUid)
            .mapNotNull { names[it]?.trim()?.takeIf(String::isNotEmpty) }
        return if (readerNames.isEmpty()) "Read" else "Read by ${readerNames.joinToString(", ")}"
    }
}
