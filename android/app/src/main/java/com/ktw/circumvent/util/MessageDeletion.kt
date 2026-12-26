package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import java.time.ZoneId
import java.util.Locale

/**
 * "Delete for everyone": who may delete what, what the deletion writes, and how the tombstone
 * reads. Same as MessageDeletion.swift on the iPhone, and as isSoftDeleteBySender in
 * firebase/firestore.rules.
 */
object MessageDeletion {
    /** When there's no name to show. The rules also know this exact text. */
    const val DELETED_LABEL = "Message deleted"

    /** `senderId` of lines the server writes, such as "Kraig added Logan". */
    private const val SYSTEM_SENDER = "system"

    /**
     * Removed from the message document. Only `senderId`, `type` and `createdAt` stay, so this
     * also lists what only the iPhone app writes; the rules refuse a deletion that leaves any
     * content behind.
     */
    val clearedFields = listOf(
        "text", "formatting", "celebration", "editedAt", "mediaPath", "thumbnailPath", "contentType",
        "width", "height", "durationSeconds", "sizeBytes", "waveform", "gif", "replyTo",
        "poll", "votes", "mentions", "game",
        "reactions", "tapbacks", "readBy", "playedBy",
    )

    /** People can delete only their own messages, once. */
    fun canDelete(message: Message, currentUid: String?): Boolean =
        !currentUid.isNullOrEmpty() && !message.isDeleted && message.senderId == currentUid

    /**
     * "Message deleted by Kraig", or "Message deleted" when the name isn't known.
     *
     * @param names uid to display name, only for people whose name is known.
     */
    fun tombstoneText(message: Message, names: Map<String, String>): String =
        label(names[message.deletedBy ?: message.senderId])

    /** When it was deleted; when it was sent while the server hasn't set that time yet. */
    fun tombstoneTimeText(
        message: Message,
        nowMs: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault(),
        locale: Locale = Locale.getDefault(),
    ): String {
        val at = message.deletedAtEpochMs ?: message.createdAtEpochMs
        return "Deleted ${RelativeTimestamp.messageStamp(at, nowMs, zone, locale)}"
    }

    /**
     * New chat list preview when [message] is the chat's latest one; null when the preview is
     * about another message and has to stay.
     */
    fun chatPreviewAfterDeleting(
        message: Message,
        messages: List<Message>,
        chat: Chat?,
        deleterName: String?,
    ): String? {
        if (!isLatestInChat(message, messages, chat)) return null
        return label(deleterName).take(280)
    }

    /** Whether the chat list preview is about [message]. */
    fun isLatestInChat(message: Message, messages: List<Message>, chat: Chat?): Boolean {
        // Lines from the server never become the preview, so one after the message doesn't count.
        if (messages.lastOrNull { it.senderId != SYSTEM_SENDER }?.id != message.id) return false
        // The latest may be of a kind this app doesn't show yet, such as a voice message.
        val lastMessageAt = chat?.lastMessageAtEpochMs
        return lastMessageAt == null || message.createdAtEpochMs >= lastMessageAt
    }

    /**
     * The message's files, only when they are in the sender's own folder of this chat: the only
     * place Storage rules let them delete from.
     */
    fun storagePathsToDelete(message: Message): List<String> {
        val prefix = "chats/${message.chatId}/media/${message.senderId}/"
        return listOfNotNull(message.mediaPath, message.thumbnailPath)
            .filter { it.startsWith(prefix) && '/' !in it.removePrefix(prefix) }
            .distinct()
    }

    private fun label(name: String?): String {
        val trimmed = name?.trim().orEmpty()
        return if (trimmed.isEmpty()) DELETED_LABEL else "$DELETED_LABEL by $trimmed"
    }
}
