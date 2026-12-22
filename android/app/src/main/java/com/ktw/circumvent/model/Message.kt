package com.ktw.circumvent.model

data class Message(
    val id: String,
    val chatId: String,
    val senderId: String,
    val type: MessageType,
    val text: String? = null,
    val mediaPath: String? = null,
    val createdAtEpochMs: Long,
    val tapbacks: Map<String, Tapback> = emptyMap(),
    val readReceipts: List<ReadReceipt> = emptyList(),
)
