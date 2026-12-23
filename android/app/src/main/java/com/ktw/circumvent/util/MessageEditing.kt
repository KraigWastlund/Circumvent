package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers

/**
 * Editing your own text message: who may edit what, and what an edit changes. Same as
 * MessageEditing.swift on the iPhone, and as isTextEditBySender in firebase/firestore.rules.
 */
object MessageEditing {
    const val EDITED_LABEL = "Edited"

    /** Same limit as in the rules. */
    const val MAX_LENGTH = 4000

    fun canEdit(message: Message, currentUid: String?): Boolean =
        !currentUid.isNullOrEmpty() && message.senderId == currentUid &&
            !message.isGifOrPoll && MessageHelpers.copyableText(message) != null

    /** What the editor starts with: the text as the bubble shows it. */
    fun startingText(message: Message): FormattedText =
        FormattedText.of(message.text.orEmpty(), message.formatting).trimmed()

    fun isTooLong(text: String): Boolean = text.trim().length > MAX_LENGTH

    /** Whether the words differ from the message's, also when they can't be saved as they are. */
    fun isChanged(text: String, message: Message): Boolean = text.trim() != message.text.orEmpty().trim()

    fun canSave(text: String, message: Message): Boolean =
        text.isNotBlank() && !isTooLong(text) && isChanged(text, message)

    /**
     * New chat list preview when [message] is the chat's latest one; null when the preview is
     * about another message and has to stay.
     */
    fun chatPreviewAfterEditing(message: Message, newText: String, messages: List<Message>, chat: Chat?): String? =
        newText.take(280).takeIf { MessageDeletion.isLatestInChat(message, messages, chat) }
}

/**
 * An edit in progress.
 *
 * @property errorText Why the previous attempt to save this text failed.
 * @property key Stays the same while typing; tells apart two drafts, even of one message.
 */
class MessageEditDraft(
    val message: Message,
    val text: FormattedText,
    val errorText: String? = null,
    val key: Any = Any(),
) {
    fun withText(newText: String) = MessageEditDraft(message, text.withText(newText), errorText, key)
}
