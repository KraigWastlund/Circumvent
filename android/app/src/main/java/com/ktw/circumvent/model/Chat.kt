package com.ktw.circumvent.model

data class Chat(
    val id: String,
    val memberIds: List<String>,
    val isGroup: Boolean = false,
    val dmKey: String? = null,
    val title: String? = null,
    val createdBy: String,
    val createdAtEpochMs: Long,
    val updatedAtEpochMs: Long,
    val lastMessageText: String? = null,
    val lastMessageSenderId: String? = null,
    val lastMessageAtEpochMs: Long? = null,
    val typingUserIds: List<String> = emptyList(),
    /** From app versions before #259 and #260. Newer ones write `chats/{chatId}/typing/{uid}`. */
    val typingAtEpochMs: Map<String, Long> = emptyMap(),
    val lastReadAtEpochMs: Map<String, Long> = emptyMap(),
    /** When each person last chose Mark as Unread; see `ReadReceiptLogic.isUnread`. */
    val markedUnreadAtEpochMs: Map<String, Long> = emptyMap(),
    /** Set when a person deletes the chat from their list; see [isHiddenFor]. */
    val hiddenAtEpochMs: Map<String, Long> = emptyMap(),
    val mutedBy: Map<String, Boolean> = emptyMap(),
    /** The Display Name each person set for just this chat. People who left stay in it. See `ThreadNames`. */
    val memberDisplayNames: Map<String, String> = emptyMap(),
    /** The style everyone in the chat sees; null when nobody picked one this version knows. */
    val threadStyle: ThreadStyle? = null,
    /** Storage path of the background photo everyone in the chat sees. */
    val backgroundPath: String? = null,
    /** The part of that photo to keep in view; null shows its center. */
    val backgroundArea: BackgroundArea? = null,
) {
    fun isMember(userId: String): Boolean = memberIds.contains(userId)

    fun isMutedBy(userId: String): Boolean = mutedBy[userId] == true

    /** [userId] deleted the chat from their list, and there is no newer message. The same rule as in push.ts. */
    fun isHiddenFor(userId: String): Boolean {
        val hiddenAt = hiddenAtEpochMs[userId] ?: return false
        return lastMessageAtEpochMs == null || lastMessageAtEpochMs <= hiddenAt
    }

    val displayTitle: String
        get() = title?.trim().takeUnless { it.isNullOrEmpty() } ?: "Chat"
}
