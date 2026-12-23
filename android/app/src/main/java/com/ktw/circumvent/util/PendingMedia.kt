package com.ktw.circumvent.util

import androidx.compose.ui.graphics.ImageBitmap
import com.ktw.circumvent.model.Message

/** A photo, video or voice message the user is sending that isn't a message yet. */
data class PendingMedia(
    /** Also the id of the message it becomes. */
    val id: String,
    val chatId: String,
    val senderId: String,
    val kind: MediaKind,
    val phase: Phase = Phase.Preparing,
    val preview: ImageBitmap? = null,
    val width: Int? = null,
    val height: Int? = null,
    val durationSeconds: Double? = null,
    /** Voice messages only. */
    val waveform: String? = null,
) {
    sealed interface Phase {
        data object Preparing : Phase
        data class Uploading(val progress: Double) : Phase
        data object Sending : Phase

        /** Stays until it is retried or discarded, so nothing goes missing unnoticed. */
        data class Failed(val message: String, val canRetry: Boolean) : Phase
    }

    val statusText: String
        get() = when (phase) {
            Phase.Preparing -> "Preparing ${kind.noun}…"
            is Phase.Uploading -> "Uploading ${(phase.progress * 100).toInt()}%"
            Phase.Sending -> "Sending…"
            is Phase.Failed -> phase.message
        }
}

/**
 * What to show below [messages]. Not what is in there already: a message shows up in the chat
 * before the server has confirmed it, and the outbox keeps its item until then.
 */
fun List<PendingMedia>.waitingIn(chatId: String, messages: List<Message>): List<PendingMedia> {
    val inChat = filter { it.chatId == chatId }
    if (inChat.isEmpty()) return inChat
    val landed = messages.mapTo(HashSet()) { it.id }
    return inChat.filter { it.id !in landed }
}
