package com.ktw.circumvent.util

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.setValue

/**
 * How far the messages of a chat are pushed up past the newest one, to look at the background.
 *
 * It is not part of the list's own scrolling, so opening the chat, new messages and jumps know
 * nothing of it and can't end in the empty space. Only a finger that starts with the list resting
 * at the bottom opens it: a swipe down from older messages stops at the newest one as always.
 *
 * No views, so it can be unit tested. Everything is in pixels.
 */
class ThreadLift {
    /** Zero when the newest message is in its normal place. */
    var lift by mutableFloatStateOf(0f)
        private set

    private var viewportHeight by mutableFloatStateOf(0f)

    /** Infinite when the messages fill the screen: then the exact height makes no difference. */
    private var contentHeight by mutableFloatStateOf(Float.POSITIVE_INFINITY)

    private var mayOpen = false

    /** The tallest the list was since the messages were pushed up. */
    private var tallestViewport = 0f

    val isOpen: Boolean get() = lift > 0f

    /** What a chat that doesn't fill the screen leaves free below its messages. */
    private val spare: Float get() = (viewportHeight - contentHeight).coerceAtLeast(0f)

    /** Everything is off the top of the screen. */
    private val maxLift: Float get() = minOf(viewportHeight, contentHeight)

    /**
     * The space to keep free below the newest message. The list puts a chat that doesn't fill the
     * screen at the top by itself, but not once there is space to keep free, so that is included.
     */
    val spaceBelow: Float get() = if (isOpen) minOf(lift + spare, viewportHeight) else 0f

    /** @param allRowsHeight Null when not all rows are on screen. */
    fun measured(viewportHeight: Float, allRowsHeight: Float?) {
        this.viewportHeight = viewportHeight
        if (isOpen) tallestViewport = maxOf(tallestViewport, viewportHeight)
        val height = allRowsHeight ?: if (isOpen) return else Float.POSITIVE_INFINITY
        if (height == contentHeight) return
        val spareBefore = spare
        contentHeight = height
        // A row that is new or grows doesn't make the others jump.
        if (isOpen) lift = (lift + spareBefore - spare).coerceIn(0f, maxLift)
    }

    /** A finger comes down on the list. */
    fun touched(isAtBottom: Boolean) {
        mayOpen = isOpen || isAtBottom
    }

    /** Before the list scrolls. Returns what is used up of [delta], which is positive for down. */
    fun beforeScroll(delta: Float): Float {
        if (delta <= 0f || !isOpen) return 0f
        val used = minOf(delta, lift)
        lift -= used
        return used
    }

    /**
     * After the list scrolled.
     * @param consumed What the list used, negative on the way to the newest message.
     * @param left What it had no use for, negative when it is at the bottom.
     */
    fun afterScroll(consumed: Float, left: Float): Float {
        if (consumed < 0f) mayOpen = false
        if (left >= 0f || !mayOpen) return 0f
        val before = lift
        if (!isOpen) tallestViewport = viewportHeight
        lift = (before - left).coerceIn(before, maxOf(before, maxLift))
        return before - lift
    }

    /** One step of the way back to the normal place, slower toward the end. */
    fun closeStep(elapsedMs: Float) {
        val next = lift * kotlin.math.exp(-elapsedMs / CLOSE_TIME_MS)
        lift = if (next < 0.5f) 0f else next
    }

    fun closeNow() {
        lift = 0f
    }

    /** Whether to go back when the finger is off: it was hardly pushed up, or the keyboard opened. */
    fun shouldClose(density: Float): Boolean =
        isOpen && (lift < MIN_LIFT * density || viewportHeight < tallestViewport - KEYBOARD_HEIGHT * density)

    private companion object {
        const val CLOSE_TIME_MS = 80f

        /** In dp. A bit of extra swipe at the bottom leaves no gap. */
        const val MIN_LIFT = 56f

        /** In dp. More than the typing line or a growing message box take away. */
        const val KEYBOARD_HEIGHT = 140f
    }
}
