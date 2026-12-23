package com.ktw.circumvent.model

data class Message(
    val id: String,
    val chatId: String,
    val senderId: String,
    val type: MessageType,
    val text: String? = null,
    val mediaPath: String? = null,
    val thumbnailPath: String? = null,
    val width: Int? = null,
    val height: Int? = null,
    val durationSeconds: Double? = null,
    val sizeBytes: Long? = null,
    val contentType: String? = null,
    val createdAtEpochMs: Long,
    val tapbacks: Map<String, Tapback> = emptyMap(),
    val readReceipts: List<ReadReceipt> = emptyList(),
    /** Written on this device but not confirmed by the server yet (offline or on its way). */
    val isSending: Boolean = false,
)
