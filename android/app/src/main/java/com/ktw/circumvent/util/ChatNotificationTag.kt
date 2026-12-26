package com.ktw.circumvent.util

import com.ktw.circumvent.model.Chat

/**
 * Names a notification after its chat, so the app can find and clear it, including one
 * Android showed while the app was closed: "chat/<chatId>/<sentAtMs>/<messageId>".
 * The time is "-" for join requests, which reading the chat elsewhere doesn't answer.
 * Event reminders have no such tag: the chat doesn't show them, so opening it leaves them.
 * Keep the same as chatNotificationTag in firebase/functions/src/push.ts.
 */
data class ChatNotificationTag(val chatId: String, val sentAtEpochMs: Long?, val id: String) {
    override fun toString(): String = "$PREFIX/$chatId/${sentAtEpochMs ?: "-"}/$id"

    /**
     * True when the notification no longer stands for something unread: its message was read
     * (maybe on another device), the chat was deleted from the list since, or it counts on the
     * app icon ([badged]) and the chat is now muted.
     */
    fun isStale(chat: Chat, uid: String, badged: Boolean): Boolean {
        if (chat.id != chatId || sentAtEpochMs == null) return false
        if (badged && chat.isMutedBy(uid)) return true
        if ((chat.hiddenAtEpochMs[uid] ?: Long.MIN_VALUE) >= sentAtEpochMs) return true
        val readAt = chat.lastReadAtEpochMs[uid] ?: return false
        return readAt >= sentAtEpochMs
    }

    companion object {
        private const val PREFIX = "chat"

        fun parse(tag: String?): ChatNotificationTag? {
            val parts = tag?.split("/", limit = 4) ?: return null
            if (parts.size != 4 || parts[0] != PREFIX || parts[1].isEmpty()) return null
            return ChatNotificationTag(parts[1], parts[2].toLongOrNull(), parts[3])
        }
    }
}
