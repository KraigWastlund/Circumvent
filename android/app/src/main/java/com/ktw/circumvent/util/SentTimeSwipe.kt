package com.ktw.circumvent.util

import kotlin.math.abs

/**
 * Pulling a chat sideways to see when each message was sent. Distances count in the direction that
 * shows the times: to the left, or to the right on phones set to a right-to-left language. Same as
 * ThreadTimeReveal.swift on the iPhone.
 */
object SentTimeSwipe {
    /** How far the messages move: with the finger until the times are out, then less and less. */
    fun offset(pulled: Float, width: Float): Float {
        if (pulled <= 0) return 0f
        if (width <= 0 || pulled <= width) return pulled
        val extra = pulled - width
        return width + extra * 0.4f / (1 + extra / width)
    }

    /** Only a drag that is clearly sideways; the rest is scrolling. */
    fun starts(pulled: Float, vertical: Float): Boolean = pulled > 0 && pulled > abs(vertical) * 1.5f
}
