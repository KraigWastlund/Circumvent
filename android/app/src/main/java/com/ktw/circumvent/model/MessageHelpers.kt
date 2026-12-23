package com.ktw.circumvent.model

object MessageHelpers {
    fun previewText(message: Message): String =
        when (message.type) {
            MessageType.TEXT -> {
                val trimmed = message.text?.trim().orEmpty()
                trimmed.ifEmpty { "New message" }
            }
            MessageType.IMAGE -> "Photo"
            MessageType.VIDEO -> "Video"
        }

    /**
     * Text that Copy and Select Text work on, exactly as the bubble shows it; null for anything
     * that isn't a text message with content.
     */
    fun copyableText(message: Message): String? =
        message.text?.trim()?.takeIf { message.type == MessageType.TEXT && it.isNotEmpty() }

    fun applyingTapback(message: Message, tapback: Tapback, userId: String): Message =
        message.copy(tapbacks = message.tapbacks + (userId to tapback))

    fun removingTapback(message: Message, userId: String): Message =
        message.copy(tapbacks = message.tapbacks - userId)

    fun markingRead(message: Message, userId: String, readAtEpochMs: Long): Message {
        val remaining = message.readReceipts.filterNot { it.userId == userId }
        return message.copy(readReceipts = remaining + ReadReceipt(userId, readAtEpochMs))
    }

    fun isRead(message: Message, userId: String): Boolean =
        message.readReceipts.any { it.userId == userId }
}
