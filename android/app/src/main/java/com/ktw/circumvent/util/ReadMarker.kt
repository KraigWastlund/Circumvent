package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message

/**
 * Decides when an open chat has to be marked read. Several things ask at the same moment (the chat
 * opens, its messages load, its document changes), and only the first of them gets a yes.
 */
class ReadMarker(private val currentUid: String) {
    /** What a write marks as read: the newest message of someone else, and a Mark as Unread. */
    data class Mark(val upToEpochMs: Long?, val markedUnreadAtEpochMs: Long?)

    private var latest: Mark? = null

    /** What to mark read now, or null when nothing has to be written. */
    fun next(chat: Chat, messages: List<Message>): Mark? {
        if (!ReadReceiptLogic.needsMarkRead(chat, messages, currentUid)) return null
        val fromChat = chat.lastMessageAtEpochMs.takeIf { chat.lastMessageSenderId != currentUid }
        val fromMessages = messages.lastOrNull { ReadReceiptLogic.canBeUnread(it, currentUid) }?.createdAtEpochMs
        val mark = Mark(
            upToEpochMs = listOfNotNull(fromChat, fromMessages).maxOrNull(),
            markedUnreadAtEpochMs = chat.markedUnreadAtEpochMs[currentUid],
        )
        if (mark == latest) return null
        latest = mark
        return mark
    }

    /** Saving [mark] failed, so the next time counts again. */
    fun failed(mark: Mark) {
        if (latest == mark) latest = null
    }
}
