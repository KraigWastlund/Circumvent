package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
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
    fun startingText(message: Message): FormattedText = MessageHelpers.formattedText(message)

    /** Why [text] can't be sent or saved; null when it fits. */
    fun limitText(text: FormattedText): String? {
        val trimmed = text.trimmed()
        return when {
            trimmed.text.length > MAX_LENGTH -> "Messages can be up to %,d characters.".format(MAX_LENGTH)
            trimmed.hasTooMuchFormatting -> "This message has too much formatting. Remove some of it."
            else -> null
        }
    }

    /** Whether the words, their formatting or the effect differ from the message's, also when they can't be saved as they are. */
    fun isChanged(text: FormattedText, message: Message, effect: MessageEffect? = message.effect): Boolean =
        effect != message.effect || !text.trimmed().looksLike(startingText(message))

    fun canSave(text: FormattedText, message: Message, effect: MessageEffect? = message.effect): Boolean =
        text.text.isNotBlank() && limitText(text) == null && isChanged(text, message, effect)

    /**
     * New chat list preview when [message] is the chat's latest one; null when the preview is
     * about another message and has to stay.
     */
    fun chatPreviewAfterEditing(message: Message, newText: String, messages: List<Message>, chat: Chat?): String? =
        MessageCipher.preview(newText).takeIf { MessageDeletion.isLatestInChat(message, messages, chat) }
}
