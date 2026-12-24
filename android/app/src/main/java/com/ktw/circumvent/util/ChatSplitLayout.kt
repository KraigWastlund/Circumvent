package com.ktw.circumvent.util

import kotlin.math.roundToInt

/** When the chat list is beside the chat, as on iPad. Sizes are the app window's, in dp. */
object ChatSplitLayout {
    /** Less leaves too little room for the chat. */
    private const val MIN_WIDTH = 700

    /** A phone on its side is wide enough, but not this tall. */
    private const val MIN_HEIGHT = 600

    fun isSideBySide(width: Float, height: Float): Boolean =
        width.roundToInt() >= MIN_WIDTH && height.roundToInt() >= MIN_HEIGHT

    fun listWidth(width: Float): Float = (width * 0.36f).coerceIn(280f, 360f)
}
