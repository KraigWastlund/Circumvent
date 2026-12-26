package com.ktw.circumvent.util

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Decides when a drag on a full-screen photo closes it. Distances in dp, speeds in dp per second. */
object PhotoSwipeDismiss {
    private const val DISMISS_DISTANCE = 120f
    private const val FLICK_DISTANCE = 20f
    private const val FLICK_VELOCITY = 800f

    /** Upward speed at release that means the person changed their mind. */
    private const val CANCEL_VELOCITY = -200f
    private const val FADE_DISTANCE = 350f

    /** Only a mostly-downward drag on a photo that isn't zoomed in starts to close it. */
    fun shouldBegin(drag: Offset, scale: Float): Boolean = scale <= 1f && drag.y > abs(drag.x)

    /** Far enough, or fast enough, and not heading back up. */
    fun shouldDismiss(distance: Float, velocity: Float): Boolean = when {
        velocity <= CANCEL_VELOCITY -> false
        distance >= DISMISS_DISTANCE -> true
        else -> distance >= FLICK_DISTANCE && velocity >= FLICK_VELOCITY
    }

    fun backgroundAlpha(distance: Float): Float = 1f - (distance / FADE_DISTANCE).coerceIn(0f, 1f)
}

/** Zoom of a full-screen photo. [offset] is how far its center is from the screen's center, in pixels. */
data class PhotoZoom(val scale: Float = 1f, val offset: Offset = Offset.Zero) {
    /** Zooms around [centroid] and moves by [pan], keeping the photo's edges from coming inside the screen. */
    fun transformed(zoom: Float, centroid: Offset, pan: Offset, photo: Size, screen: Size): PhotoZoom {
        val newScale = (scale * zoom).coerceIn(1f, MAX_SCALE)
        val fromCenter = centroid - Offset(screen.width / 2, screen.height / 2)
        val moved = fromCenter - (fromCenter - offset) * (newScale / scale) + pan
        return PhotoZoom(newScale, clamped(moved, newScale, photo, screen))
    }

    /** Whether a sideways drag still moves the photo. At its edge the drag goes to the next photo instead. */
    fun canPanSideways(dragX: Float, photo: Size, screen: Size): Boolean {
        val panned = transformed(1f, Offset.Zero, Offset(dragX, 0f), photo, screen)
        return abs(panned.offset.x - offset.x) >= 1f
    }

    /** Double-tap: zooms in on the tapped point, or back out. */
    fun toggled(tap: Offset, photo: Size, screen: Size): PhotoZoom =
        if (scale > 1f) PhotoZoom() else transformed(DOUBLE_TAP_SCALE, tap, Offset.Zero, photo, screen)

    companion object {
        const val MAX_SCALE = 5f
        const val DOUBLE_TAP_SCALE = 2.5f

        /** [photo] as large as fits on [screen]. */
        fun fitted(photo: Size, screen: Size): Size {
            if (photo.width <= 0f || photo.height <= 0f) return screen
            val scale = min(screen.width / photo.width, screen.height / photo.height)
            return Size(photo.width * scale, photo.height * scale)
        }

        private fun clamped(offset: Offset, scale: Float, photo: Size, screen: Size): Offset {
            val fitted = fitted(photo, screen)
            val maxX = max(0f, (fitted.width * scale - screen.width) / 2)
            val maxY = max(0f, (fitted.height * scale - screen.height) / 2)
            return Offset(offset.x.coerceIn(-maxX, maxX), offset.y.coerceIn(-maxY, maxY))
        }
    }
}
