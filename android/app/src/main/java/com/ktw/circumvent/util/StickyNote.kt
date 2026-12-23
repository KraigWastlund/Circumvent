package com.ktw.circumvent.util

import java.text.BreakIterator
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Where and how one sticky note sits. Everything comes from the message id, so a note keeps its
 * spot and angle when the thread reloads or new messages arrive, and has the same ones on the
 * iPhone (StickyNote in ThreadStyleViews.swift). Change both or neither. Sizes are in dp.
 *
 * @property position 0 is the left edge of the thread, 1 the right edge.
 * @property tilt Degrees, between 1.5 and 5 either way. See [angle].
 */
data class StickyNote(val position: Double, val tilt: Double) {
    data class Size(val width: Double, val height: Double)

    enum class Paper(val color: RgbColor) {
        YELLOW(RgbColor(255, 237, 138)),
        PINK(RgbColor(255, 194, 214)),
        BLUE(RgbColor(176, 222, 250)),
        GREEN(RgbColor(196, 235, 168)),
        ORANGE(RgbColor(255, 207, 148)),
    }

    /** The tilt, eased off on tall notes so their corners stay on screen. */
    fun angle(size: Size): Double {
        if (size.height <= 0) return tilt
        val limit = asin(min(1.0, 2 * MAX_SIDE_OVERHANG / size.height)) * 180 / PI
        return tilt.coerceIn(-limit, limit)
    }

    /** How far the turned note reaches past its own frame on each side, and above and below. */
    fun overhang(size: Size): Size {
        val radians = abs(angle(size)) * PI / 180
        return Size(
            width = max(0.0, (size.width * cos(radians) + size.height * sin(radians) - size.width) / 2),
            height = max(0.0, (size.width * sin(radians) + size.height * cos(radians) - size.height) / 2),
        )
    }

    /** Left edge of the note's own frame, keeping the turned note inside [containerWidth]. */
    fun originX(size: Size, containerWidth: Double): Double {
        val side = overhang(size).width
        return side + max(0.0, containerWidth - size.width - side * 2) * position
    }

    companion object {
        /** Farthest a turned note's corners may stick out past each side of its own frame. */
        const val MAX_SIDE_OVERHANG = 10.0

        /** Paper of a deleted message. */
        val deletedPaper = RgbColor(235, 235, 235)

        fun of(id: String): StickyNote {
            val hash = stableHash(id)
            val amount = 1.5 + 3.5 * ((hash shr 16) and 0xFFFFu).toDouble() / 0xFFFF
            return StickyNote(
                position = (hash and 0xFFFFu).toDouble() / 0xFFFF,
                tilt = if ((hash shr 32) and 1u == 0uL) amount else -amount,
            )
        }

        fun paper(id: String): Paper = Paper.entries[((stableHash(id) shr 40) % Paper.entries.size.toULong()).toInt()]

        /** Wider paper for longer messages, and for ones with large text. */
        fun textWidth(text: String, hasLargeText: Boolean = false): Int {
            val count = characterCount(text) * if (hasLargeText) 2 else 1
            return if (count <= 60) 170 else if (count <= 160) 210 else 260
        }

        /** Counts an emoji as one, like Swift. */
        private fun characterCount(text: String): Int {
            val characters = BreakIterator.getCharacterInstance().apply { setText(text) }
            var count = 0
            while (characters.next() != BreakIterator.DONE) count++
            return count
        }

        /** FNV-1a with a final mix. */
        fun stableHash(text: String): ULong {
            var hash = 0xcbf29ce484222325uL
            for (byte in text.encodeToByteArray()) {
                hash = (hash xor byte.toUByte().toULong()) * 0x100000001b3uL
            }
            hash = (hash xor (hash shr 30)) * 0xbf58476d1ce4e5b9uL
            hash = (hash xor (hash shr 27)) * 0x94d049bb133111ebuL
            return hash xor (hash shr 31)
        }
    }
}
