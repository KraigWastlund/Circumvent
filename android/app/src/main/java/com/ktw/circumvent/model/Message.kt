package com.ktw.circumvent.model

data class Message(
    val id: String,
    val chatId: String,
    val senderId: String,
    val type: MessageType,
    val text: String? = null,
    /** Bold, lists and so on from the iPhone app, as stored; see FormattedText. */
    val formatting: String? = null,
    /** Has the type of a text message, but its text only stands in for a GIF or poll. */
    val isGifOrPoll: Boolean = false,
    val isEdited: Boolean = false,
    val mediaPath: String? = null,
    val thumbnailPath: String? = null,
    val createdAtEpochMs: Long,
    val tapbacks: Map<String, Tapback> = emptyMap(),
    val readReceipts: List<ReadReceipt> = emptyList(),
    /** Deleted for everyone. Its content is gone; only who deleted it and when is left. */
    val isDeleted: Boolean = false,
    /** Null while the server hasn't confirmed the deletion. */
    val deletedAtEpochMs: Long? = null,
    val deletedBy: String? = null,
)
