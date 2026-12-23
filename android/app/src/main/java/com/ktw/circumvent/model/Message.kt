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
    /** A voice message's bar heights as stored; see VoiceWaveform. */
    val waveform: String? = null,
    /** A GIF from KLIPY. The type is then [MessageType.TEXT] and the text only stands in for it. */
    val gif: GifAttachment? = null,
    val createdAtEpochMs: Long,
    val tapbacks: Map<String, Tapback> = emptyMap(),
    val readReceipts: List<ReadReceipt> = emptyList(),
    /** Written on this device but not confirmed by the server yet (offline or on its way). */
    val isSending: Boolean = false,
) {
    /** A voice message with a recording to play. */
    val isVoice: Boolean get() = type == MessageType.AUDIO && !mediaPath.isNullOrEmpty()
}
