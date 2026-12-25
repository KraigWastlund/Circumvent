package com.ktw.circumvent.model

import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.MessageDeletion

object MessageHelpers {
    fun previewText(message: Message): String {
        if (message.isDeleted) return MessageDeletion.DELETED_LABEL
        if (message.game == GameKind.WORD_GUESS) return WordGuess.NAME
        return when (message.type) {
            MessageType.TEXT -> {
                val trimmed = message.text?.trim().orEmpty()
                trimmed.ifEmpty { "New message" }
            }
            MessageType.IMAGE -> "Photo"
            MessageType.VIDEO -> "Video"
            MessageType.AUDIO -> "Voice message"
            MessageType.MEMBER_ADDED -> {
                val trimmed = message.text?.trim().orEmpty()
                trimmed.ifEmpty { "Someone was added" }
            }
            MessageType.LIST_CHANGE -> {
                val trimmed = message.text?.trim().orEmpty()
                trimmed.ifEmpty { "A list was updated" }
            }
        }
    }

    /**
     * Text that Copy and Select Text work on, exactly as the bubble shows it; null for anything
     * that isn't a text message with content.
     */
    fun copyableText(message: Message): String? =
        message.text?.trim()?.takeIf {
            !message.isDeleted && message.type == MessageType.TEXT && !message.isStandIn && it.isNotEmpty()
        }

    /** What a text message's bubble shows: [previewText] with the message's formatting. */
    fun formattedText(message: Message): FormattedText =
        if (copyableText(message) == null) {
            FormattedText.of(previewText(message), null)
        } else {
            FormattedText.of(message.text.orEmpty(), message.formatting).trimmed()
        }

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
