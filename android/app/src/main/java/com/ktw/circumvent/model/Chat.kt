package com.ktw.circumvent.model

data class Chat(
    val id: String,
    val memberIds: List<String>,
    val memberPhones: Map<String, String> = emptyMap(),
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
    val typingAtEpochMs: Map<String, Long> = emptyMap(),
    val lastReadAtEpochMs: Map<String, Long> = emptyMap(),
    val mutedBy: Map<String, Boolean> = emptyMap(),
) {
    fun isMember(userId: String): Boolean = memberIds.contains(userId)

    fun isMutedBy(userId: String): Boolean = mutedBy[userId] == true

    val displayTitle: String
        get() = title?.trim().takeUnless { it.isNullOrEmpty() } ?: "Chat"
}
