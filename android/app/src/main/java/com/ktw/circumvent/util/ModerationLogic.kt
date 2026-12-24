package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message

/** Why someone is reported. Wire values match `REPORT_REASONS` in the Cloud Functions. */
enum class ReportReason(val wireValue: String, val title: String) {
    HARASSMENT("harassment", "Harassment or bullying"),
    SEXUAL("sexual", "Sexual content"),
    VIOLENCE("violence", "Violence or threats"),
    SPAM("spam", "Spam or scam"),
    OTHER("other", "Something else"),
}

/** Who or what is being reported. */
data class ReportTarget(
    val chatId: String,
    val uid: String,
    val name: String,
    /** Set when one message is reported instead of the person. */
    val messageId: String? = null,
)

/** A report being written, on its way, or sent. */
data class ReportDraft(
    val target: ReportTarget,
    val reason: ReportReason? = null,
    val note: String = "",
    val isSending: Boolean = false,
    val isSent: Boolean = false,
    val error: String? = null,
) {
    val canSend: Boolean get() = reason != null && !isSending && !isSent
}

object ModerationLogic {
    /** The server counts UTF-16 units, as [String.length] does. */
    const val MAX_NOTE_LENGTH = 1000

    /** The note as sent, without cutting an emoji's surrogate pair in half. */
    fun note(raw: String): String {
        val cut = raw.trim().take(MAX_NOTE_LENGTH)
        return if (cut.lastOrNull()?.isHighSurrogate() == true) cut.dropLast(1) else cut
    }

    /** Other people's messages, except deleted ones (nothing left to look at) and system lines. */
    fun canReport(message: Message, currentUid: String?): Boolean =
        !currentUid.isNullOrEmpty() && !message.isDeleted && !message.type.isSystem && message.senderId != currentUid

    /** The other person in a 1:1 chat, when the current user has blocked them. */
    fun blockedPerson(chat: Chat?, currentUid: String?, blockedUids: List<String>): String? {
        if (chat == null || chat.isGroup || currentUid.isNullOrEmpty()) return null
        return ChatIdentity.otherMemberId(chat, currentUid)?.takeIf { it in blockedUids }
    }

    /** Only the group's creator can remove someone, as in the rules. They leave with Leave group instead. */
    fun canRemove(uid: String, chat: Chat, currentUid: String?): Boolean =
        currentUid != null && chat.isGroup && chat.createdBy == currentUid && uid != currentUid &&
            chat.isMember(uid) && chat.isMember(currentUid)
}
