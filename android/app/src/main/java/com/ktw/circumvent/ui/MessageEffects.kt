package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Rect
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect

/**
 * Which message effects play in an open chat, and when.
 *
 * An effect plays by itself once: when its message arrives while the chat is on screen, or on
 * opening the chat when it arrived since the user last read it. Messages read before never play by
 * themselves. Tapping a message plays its effect again.
 */
class MessageEffects {
    class Play(val messageId: String, val effect: MessageEffect)

    var playing by mutableStateOf<Play?>(null)
        private set

    /** Seconds into [playing]. Read it only while drawing, so playing doesn't recompose the messages. */
    var time by mutableFloatStateOf(0f)

    /** Where the playing message is in the window; null while it isn't on screen. */
    var target by mutableStateOf<Rect?>(null)

    /** Messages in invisible ink that were tapped. They are hidden again when the chat is reopened. */
    private var revealed by mutableStateOf(emptySet<String>())
    private val waiting = ArrayDeque<Play>()
    private val handled = mutableSetOf<String>()
    private var readAtEpochMs: Long? = null

    /**
     * The chat came on screen. Only the first time counts, before it is marked read.
     * @param readAtEpochMs When the user last read it; null if never.
     */
    fun opened(readAtEpochMs: Long?) {
        if (this.readAtEpochMs == null) this.readAtEpochMs = readAtEpochMs ?: 0
    }

    /**
     * Call when messages load or change while they are on screen.
     * @param animate False when animations are turned off on the phone.
     */
    fun arrived(messages: List<Message>, animate: Boolean) {
        val since = readAtEpochMs ?: return
        val new = messages.filter { it.effect != null && it.createdAtEpochMs > since && handled.add(it.id) }
        if (!animate) return
        // After a long time away only the last few.
        new.takeLast(MAX_WAITING).forEach { message ->
            val effect = message.effect ?: return@forEach
            if (EffectMotion.duration(effect) > 0) waiting += Play(message.id, effect)
        }
        if (playing == null) next()
    }

    /** The user tapped the message. */
    fun tapped(message: Message, animate: Boolean) {
        val effect = message.effect ?: return
        if (effect == MessageEffect.INVISIBLE_INK) {
            revealed = if (message.id in revealed) revealed - message.id else revealed + message.id
        } else if (animate) {
            waiting.clear()
            start(Play(message.id, effect))
        }
    }

    fun isHidden(message: Message): Boolean =
        message.effect == MessageEffect.INVISIBLE_INK && !message.isDeleted && message.id !in revealed

    /** [play] is over. */
    fun finished(play: Play) {
        if (playing === play) next()
    }

    fun stop() {
        waiting.clear()
        start(null)
    }

    private fun next() = start(waiting.removeFirstOrNull())

    private fun start(play: Play?) {
        time = 0f
        // The same message is still where it was.
        if (play?.messageId != playing?.messageId) target = null
        playing = play
    }

    private companion object {
        const val MAX_WAITING = 3
    }
}
