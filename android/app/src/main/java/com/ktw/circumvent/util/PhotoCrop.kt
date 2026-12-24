package com.ktw.circumvent.util

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Where a photo sits behind the crop circle. Offsets move the photo's center away from the
 * circle's center, in screen pixels. The photo always covers the whole circle.
 */
data class PhotoCrop(
    val imageWidth: Int,
    val imageHeight: Int,
    val diameter: Float = 1f,
    val zoom: Float = 1f,
    val offsetX: Float = 0f,
    val offsetY: Float = 0f,
) {
    /** Screen pixels per photo pixel: at zoom 1 the photo's short side equals the circle. */
    val scale: Float get() = diameter / max(1, min(imageWidth, imageHeight)) * zoom

    /** Zooms around a point, given from the circle's center, then moves. */
    fun transformed(panX: Float, panY: Float, zoomBy: Float, aroundX: Float = 0f, aroundY: Float = 0f): PhotoCrop {
        val newZoom = (zoom * zoomBy).coerceIn(1f, MAX_ZOOM)
        val ratio = newZoom / zoom
        return copy(
            zoom = newZoom,
            offsetX = (offsetX - aroundX) * ratio + aroundX + panX,
            offsetY = (offsetY - aroundY) * ratio + aroundY + panY,
        ).clamped()
    }

    /** The same part of the photo in a circle of another size. */
    fun withDiameter(newDiameter: Float): PhotoCrop {
        val size = max(1f, newDiameter)
        val ratio = size / diameter
        return copy(diameter = size, offsetX = offsetX * ratio, offsetY = offsetY * ratio).clamped()
    }

    /** The square around the circle, in photo pixels. */
    fun square(): Square {
        val side = (diameter / scale).roundToInt().coerceIn(1, min(imageWidth, imageHeight))
        val left = (imageWidth / 2f - offsetX / scale - side / 2f).roundToInt()
        val top = (imageHeight / 2f - offsetY / scale - side / 2f).roundToInt()
        return Square(left.coerceIn(0, imageWidth - side), top.coerceIn(0, imageHeight - side), side)
    }

    private fun clamped(): PhotoCrop {
        val maxX = max(0f, (imageWidth * scale - diameter) / 2)
        val maxY = max(0f, (imageHeight * scale - diameter) / 2)
        return copy(offsetX = offsetX.coerceIn(-maxX, maxX), offsetY = offsetY.coerceIn(-maxY, maxY))
    }

    data class Square(val left: Int, val top: Int, val side: Int)

    companion object {
        const val MAX_ZOOM = 4f
    }
}
