package com.ktw.circumvent.util

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.roundToInt

/** An opaque color, each part 0–255. */
data class RgbColor(val red: Int, val green: Int, val blue: Int) {
    /** `#RRGGBB`, the only format the Firestore rules accept. */
    val hex: String
        get() = "#" + listOf(red, green, blue).joinToString("") {
            it.toString(16).uppercase().padStart(2, '0')
        }

    /** WCAG contrast ratio with white text, 1–21. */
    val contrastWithWhite: Double
        get() = 1.05 / (luminance + 0.05)

    /** Black text reads better on this color than white. The better one is always at least 4.5:1. */
    val prefersDarkText: Boolean
        get() = 21 / contrastWithWhite > contrastWithWhite

    private val luminance: Double
        get() = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)

    /** WCAG contrast ratio, 1–21. */
    fun contrastWith(other: RgbColor): Double =
        (maxOf(luminance, other.luminance) + 0.05) / (minOf(luminance, other.luminance) + 0.05)

    /**
     * This color as text on [background]: mixed toward white or black in small steps until it is
     * readable (4.5:1), so it stays close to the original. Bars and edges, which only have to be
     * seen, need less [contrast].
     */
    fun readableOn(background: RgbColor, contrast: Double = 4.5): RgbColor {
        val target = if (background.prefersDarkText) 0 else 255
        fun mix(part: Int, step: Int) = part + (target - part) * step / 20
        return (0..20).asSequence()
            .map { step -> RgbColor(mix(red, step), mix(green, step), mix(blue, step)) }
            .firstOrNull { it.contrastWith(background) >= contrast }
            ?: RgbColor(target, target, target)
    }

    /** [amount] is 0 for this color, 1 for [other]. */
    fun mixedWith(other: RgbColor, amount: Double): RgbColor {
        fun mix(from: Int, to: Int) = (from + (to - from) * amount).roundToInt()
        return RgbColor(mix(red, other.red), mix(green, other.green), mix(blue, other.blue))
    }

    private fun linear(part: Int): Double {
        val value = part / 255.0
        return if (value <= 0.03928) value / 12.92 else ((value + 0.055) / 1.055).pow(2.4)
    }

    companion object {
        private val pattern = Regex("#?[0-9A-Fa-f]{6}")

        fun parse(hex: String): RgbColor? {
            val cleaned = hex.trim()
            if (!pattern.matches(cleaned)) return null
            val value = cleaned.removePrefix("#").toInt(16)
            return RgbColor(value shr 16, (value shr 8) and 0xFF, value and 0xFF)
        }
    }
}

/** [hue] is 0–360 degrees; [saturation] and [brightness] are 0–1. */
data class HsvColor(val hue: Float, val saturation: Float, val brightness: Float) {
    fun toRgb(): RgbColor {
        val chroma = brightness * saturation
        val sector = (hue % 360f) / 60f
        val second = chroma * (1 - abs(sector % 2 - 1))
        val (red, green, blue) = when (sector.toInt()) {
            0 -> Triple(chroma, second, 0f)
            1 -> Triple(second, chroma, 0f)
            2 -> Triple(0f, chroma, second)
            3 -> Triple(0f, second, chroma)
            4 -> Triple(second, 0f, chroma)
            else -> Triple(chroma, 0f, second)
        }
        val base = brightness - chroma
        fun byte(part: Float) = ((part + base) * 255).roundToInt().coerceIn(0, 255)
        return RgbColor(byte(red), byte(green), byte(blue))
    }

    /** The nearest everyday name for [hue], read aloud by TalkBack. */
    val hueName: String
        get() = when (hue) {
            in 15f..<45f -> "Orange"
            in 45f..<70f -> "Yellow"
            in 70f..<165f -> "Green"
            in 165f..<195f -> "Cyan"
            in 195f..<255f -> "Blue"
            in 255f..<290f -> "Purple"
            in 290f..<345f -> "Pink"
            else -> "Red"
        }

    companion object {
        fun from(rgb: RgbColor): HsvColor {
            val red = rgb.red / 255f
            val green = rgb.green / 255f
            val blue = rgb.blue / 255f
            val max = maxOf(red, green, blue)
            val range = max - minOf(red, green, blue)
            val hue = when {
                range == 0f -> 0f
                max == red -> 60 * ((green - blue) / range)
                max == green -> 60 * ((blue - red) / range + 2)
                else -> 60 * ((red - green) / range + 4)
            }
            return HsvColor(if (hue < 0) hue + 360 else hue, if (max == 0f) 0f else range / max, max)
        }
    }
}
