package com.ktw.circumvent.model

/** A GIF on a message. The file stays on KLIPY's servers; the message only points to it. */
data class GifAttachment(
    val url: String,
    val width: Int,
    val height: Int,
    /** KLIPY's description, read aloud by TalkBack. */
    val title: String? = null,
)
