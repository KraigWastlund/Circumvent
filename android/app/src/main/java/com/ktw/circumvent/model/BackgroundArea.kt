package com.ktw.circumvent.model

import kotlin.math.max
import kotlin.math.min

/**
 * The part of a chat's background photo that whoever set it chose to show, in fractions (0 to 1)
 * of the full photo. The same math as `BackgroundArea` in ChatBackground.swift on the iPhone.
 */
data class BackgroundArea(val x: Double, val y: Double, val width: Double, val height: Double) {
    /** Of a photo or a screen, in any unit. */
    data class Size(val width: Double, val height: Double)

    fun wire(path: String): Map<String, Any> =
        mapOf("path" to path, "x" to x, "y" to y, "width" to width, "height" to height)

    /**
     * The part of the photo that [screen] shows: zoomed in as far as it can be with all of this
     * area in view, but always enough to fill the screen, and never past the photo's edges.
     */
    fun visible(photo: Size, screen: Size): BackgroundArea {
        if (photo.width <= 0 || photo.height <= 0 || screen.width <= 0 || screen.height <= 0) return this
        val fill = max(screen.width / photo.width, screen.height / photo.height)
        val fit = min(screen.width / (width * photo.width), screen.height / (height * photo.height))
        val scale = max(fill, fit)
        val shownWidth = min(1.0, screen.width / (photo.width * scale))
        val shownHeight = min(1.0, screen.height / (photo.height * scale))
        return BackgroundArea(
            x = x + width / 2 - shownWidth / 2,
            y = y + height / 2 - shownHeight / 2,
            width = shownWidth,
            height = shownHeight,
        ).insidePhoto()
    }

    /**
     * What [screen] shows after a pinch and drag that started with this area filling it. The point
     * under the fingers stays under them. The anchor and the drag are fractions of the screen.
     */
    fun moved(
        zoom: Double,
        anchorX: Double,
        anchorY: Double,
        dragX: Double,
        dragY: Double,
        photo: Size,
        screen: Size,
    ): BackgroundArea {
        val widest = centered(photo, screen)
        val shown = (width / max(zoom, 0.01)).coerceIn(widest.width / MAX_ZOOM, widest.width)
        val shownHeight = shown * widest.height / widest.width
        return BackgroundArea(
            x = x + anchorX * width - (anchorX + dragX) * shown,
            y = y + anchorY * height - (anchorY + dragY) * shownHeight,
            width = shown,
            height = shownHeight,
        ).insidePhoto()
    }

    private fun insidePhoto() = copy(
        x = x.coerceIn(0.0, max(0.0, 1 - width)),
        y = y.coerceIn(0.0, max(0.0, 1 - height)),
    )

    companion object {
        /** How far past "just fills the screen" the photo can be zoomed in. */
        const val MAX_ZOOM = 4.0

        /** The part of a photo that shows when it fills [screen], centered. */
        fun centered(photo: Size, screen: Size): BackgroundArea =
            BackgroundArea(0.0, 0.0, 1.0, 1.0).visible(photo, screen)

        /**
         * Reads the chat's `backgroundArea`. Null if it is invalid or belongs to another photo than
         * the one at [path]: older app versions replace only the photo and leave the old area behind.
         */
        fun fromWire(value: Any?, path: String?): BackgroundArea? {
            val map = value as? Map<*, *> ?: return null
            if (path == null || map["path"] != path) return null
            fun number(key: String) = (map[key] as? Number)?.toDouble()
            val area = BackgroundArea(
                x = number("x") ?: return null,
                y = number("y") ?: return null,
                width = number("width") ?: return null,
                height = number("height") ?: return null,
            )
            // Written so that NaN is refused too.
            val isValid = with(area) {
                x >= 0 && y >= 0 && width > 0 && height > 0 && x + width <= 1.001 && y + height <= 1.001
            }
            return area.takeIf { isValid }
        }
    }
}
