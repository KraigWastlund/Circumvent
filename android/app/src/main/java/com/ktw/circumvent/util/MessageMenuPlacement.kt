package com.ktw.circumvent.util

/** Where the long-press menu goes, in pixels. Pure geometry, so it can be unit tested. */
object MessageMenuPlacement {
    data class Box(val left: Int, val top: Int, val right: Int, val bottom: Int) {
        val isEmpty: Boolean get() = right <= left || bottom <= top
    }

    data class Point(val x: Int, val y: Int)

    /** A point as fractions of the menu's size; outside 0 to 1 it is next to the menu. */
    data class Anchor(val x: Float, val y: Float)

    /**
     * Top-left corner of the menu: below the message if it fits there, else above it, else over
     * the message's end that has more room next to it. Always inside [area] as long as the menu
     * is no larger than it.
     *
     * @param message The visible part of the message; null centers the menu.
     * @param area The part of the screen the menu may use.
     * @param alignsRight Line up with the message's right edge (own bubbles) or its left.
     */
    fun origin(
        menuWidth: Int,
        menuHeight: Int,
        message: Box?,
        area: Box,
        gap: Int,
        alignsRight: Boolean,
    ): Point {
        val maxX = maxOf(area.left, area.right - menuWidth)
        val maxY = maxOf(area.top, area.bottom - menuHeight)
        if (message == null || message.isEmpty) {
            return Point((area.left + maxX) / 2, (area.top + maxY) / 2)
        }
        val x = if (alignsRight) message.right - menuWidth else message.left
        val below = message.bottom + gap
        val above = message.top - gap - menuHeight
        val y = when {
            below <= maxY -> below
            above >= area.top -> above
            area.bottom - message.bottom >= message.top - area.top -> maxY
            else -> area.top
        }
        return Point(x.coerceIn(area.left, maxX), y.coerceIn(area.top, maxY))
    }

    /**
     * The point the menu at [origin] grows out of and shrinks back into: the middle of the
     * message, on the side the menu lines up with. Without a message, the menu's own middle.
     */
    fun growthAnchor(menuWidth: Int, menuHeight: Int, origin: Point, message: Box?, alignsRight: Boolean): Anchor {
        if (message == null || message.isEmpty || menuWidth <= 0 || menuHeight <= 0) return Anchor(0.5f, 0.5f)
        val x = if (alignsRight) message.right else message.left
        val y = (message.top + message.bottom) / 2f
        return Anchor((x - origin.x).toFloat() / menuWidth, (y - origin.y) / menuHeight)
    }
}
