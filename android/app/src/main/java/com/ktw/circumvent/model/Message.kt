package com.ktw.circumvent.model

data class Message(
    val id: String,
    val chatId: String,
    val senderId: String,
    val type: MessageType,
    val text: String? = null,
    /** Bold, lists and so on from the iPhone app, as stored; see FormattedText and MessageHelpers.formattedText. */
    val formatting: String? = null,
    /** Plays with a text message. */
    val effect: MessageEffect? = null,
    /** Members mentioned in [text]: uid -> the name as written there; see `MessageMentions`. */
    val mentions: Map<String, String> = emptyMap(),
    /** Has the type of a text message, but its text only stands in for a GIF, poll or game. */
    val isStandIn: Boolean = false,
    val isEdited: Boolean = false,
    val mediaPath: String? = null,
    val thumbnailPath: String? = null,
    val width: Int? = null,
    val height: Int? = null,
    val durationSeconds: Double? = null,
    val sizeBytes: Long? = null,
    val contentType: String? = null,
    /** A voice message's bar heights as stored; see VoiceWaveform. */
    val waveform: String? = null,
    /** A GIF from KLIPY. The type is then [MessageType.TEXT] and the text only stands in for it. */
    val gif: GifAttachment? = null,
    /** A game's card. The game has the message's id. Null for games this app doesn't know, which show the text. */
    val game: GameKind? = null,
    /** The shared list a [MessageType.LIST_CHANGE] line is about; null when the line says it was deleted. */
    val list: SharedListLink? = null,
    val createdAtEpochMs: Long,
    val tapbacks: Map<String, Tapback> = emptyMap(),
    val readReceipts: List<ReadReceipt> = emptyList(),
    /** When each person first played a voice message; never its sender. Older app versions don't save it. */
    val playedAtEpochMs: Map<String, Long> = emptyMap(),
    /** Written on this device but not confirmed by the server yet (offline or on its way). */
    val isSending: Boolean = false,
    /** Deleted for everyone. Its content is gone; only who deleted it and when is left. */
    val isDeleted: Boolean = false,
    /** Null while the server hasn't confirmed the deletion. */
    val deletedAtEpochMs: Long? = null,
    val deletedBy: String? = null,
) {
    /** A voice message with a recording to play. */
    val isVoice: Boolean get() = type == MessageType.AUDIO && !mediaPath.isNullOrEmpty()
}
