package com.ktw.circumvent.util

import androidx.compose.ui.graphics.ImageBitmap
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect

/** A photo or video picked from the library. It waits at the message box until Send is tapped. */
data class StagedMedia(
    /** Its address, for the outbox. */
    val source: String,
    val chatId: String,
    val senderId: String,
    val kind: MediaKind,
)

/** The text that was in the message box when photos were sent from it. */
data class PendingText(
    val text: FormattedText,
    val effect: MessageEffect? = null,
    /** uid -> name as written. */
    val mentions: Map<String, String> = emptyMap(),
)

/** A photo, video or voice message the user is sending that isn't a message yet, or the text sent with photos. */
data class PendingMedia(
    /** Also the id of the message it becomes. */
    val id: String,
    val chatId: String,
    val senderId: String,
    /** For [text], what it is sent with. */
    val kind: MediaKind,
    val phase: Phase = Phase.Preparing,
    val preview: ImageBitmap? = null,
    val width: Int? = null,
    val height: Int? = null,
    val durationSeconds: Double? = null,
    /** Voice messages only. */
    val waveform: String? = null,
    /** Set when this is the text of photos or videos. It becomes a message of its own, below them. */
    val text: PendingText? = null,
) {
    sealed interface Phase {
        data object Preparing : Phase
        data class Uploading(val progress: Double) : Phase
        data object Sending : Phase

        /** Text whose photos or videos aren't all sent yet. */
        data object Waiting : Phase

        /** Stays until it is retried or discarded, so nothing goes missing unnoticed. */
        data class Failed(val message: String, val canRetry: Boolean) : Phase
    }

    val statusText: String
        get() = when (phase) {
            Phase.Preparing -> "Preparing ${kind.noun}…"
            is Phase.Uploading -> "Uploading ${(phase.progress * 100).toInt()}%"
            Phase.Sending -> "Sending…"
            Phase.Waiting -> "Sends after the ${kind.noun}"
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
