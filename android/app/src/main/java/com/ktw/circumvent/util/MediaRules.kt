package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A photo or video that can be shown in the chat and opened full screen. */
sealed interface MediaViewerTarget {
    val path: String

    /** The picture to show in the chat; null for a video without a thumbnail. */
    val previewPath: String?

    data class Photo(override val path: String, val thumbnailPath: String?) : MediaViewerTarget {
        override val previewPath: String get() = thumbnailPath ?: path
    }

    data class Video(override val path: String, override val previewPath: String?) : MediaViewerTarget

    companion object {
        fun of(message: Message): MediaViewerTarget? {
            val path = message.mediaPath?.takeIf { it.isNotEmpty() } ?: return null
            val thumbnail = message.thumbnailPath?.takeIf { it.isNotEmpty() }
            return when (message.type) {
                MessageType.IMAGE -> Photo(path, thumbnail)
                MessageType.VIDEO -> Video(path, thumbnail)
                else -> null
            }
        }
    }
}

object MediaLimits {
    /** `firebase/storage.rules` keeps photos under this. */
    const val IMAGE_MAX_BYTES = 15L * 1024 * 1024
}

object ImageSizing {
    data class Size(val width: Int, val height: Int)

    private const val MAX_WIDTH = 240
    private const val MAX_HEIGHT = 320

    /** Keeps very long, thin pictures big enough to see and tap. */
    private const val MIN_SIDE = 48

    /** Size in dp of a photo or video in the chat; a square when its shape isn't known. */
    fun bubbleSize(width: Int?, height: Int?): Size {
        if (width == null || height == null || width <= 0 || height <= 0) return Size(MAX_WIDTH, MAX_WIDTH)
        val scale = min(MAX_WIDTH.toDouble() / width, MAX_HEIGHT.toDouble() / height)
        return Size(
            (width * scale).roundToInt().coerceIn(MIN_SIDE, MAX_WIDTH),
            (height * scale).roundToInt().coerceIn(MIN_SIDE, MAX_HEIGHT),
        )
    }

    /** How much to shrink while decoding (a power of two) without going below [wanted] on the longest edge. */
    fun sampleSize(width: Int, height: Int, wanted: Int): Int {
        var sample = 1
        while (max(width, height) / (sample * 2) >= wanted) sample *= 2
        return sample
    }
}

object MediaDuration {
    fun label(seconds: Double): String {
        val total = max(0, seconds.toInt())
        return String.format(Locale.ROOT, "%d:%02d", total / 60, total % 60)
    }
}
