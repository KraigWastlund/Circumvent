package com.ktw.circumvent.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.ThreadGlass

fun RgbColor.toColor() = Color(red, green, blue)

/** Ignores transparency. */
fun Color.toRgb(): RgbColor = toArgb().let { RgbColor((it shr 16) and 0xFF, (it shr 8) and 0xFF, it and 0xFF) }

/** @property solid [fill] with nothing showing through, for icons and labels on the text color. */
data class BubbleColors(val fill: Color, val text: Color, val solid: Color = fill.copy(alpha = 1f))

/**
 * A bubble in the sender's profile color, with black or white text, whichever reads better.
 * The same in light and dark mode. Null when there is no valid color.
 */
fun profileBubbleColors(hex: String?): BubbleColors? {
    val rgb = hex?.let(RgbColor::parse) ?: return null
    return BubbleColors(
        fill = rgb.toColor(),
        text = if (rgb.prefersDarkText) Color.Black else Color.White,
    )
}

/** For a sender whose color isn't known. */
@Composable
fun defaultBubbleColors(outgoing: Boolean): BubbleColors = with(MaterialTheme.colorScheme) {
    if (outgoing) BubbleColors(primaryContainer, onPrimaryContainer) else BubbleColors(surfaceVariant, onSurface)
}

/** The same colors, see-through but readable over any background photo. */
internal fun glassBubbleColors(hex: String?): BubbleColors? {
    val rgb = hex?.let(RgbColor::parse) ?: return null
    return BubbleColors(
        fill = ThreadGlass.bubble(rgb).toColor().copy(alpha = ThreadGlass.BUBBLE_OPACITY.toFloat()),
        text = if (rgb.prefersDarkText) Color.Black else Color.White,
    )
}

/** A bubble in this chat, with or without a background photo. */
@Composable
internal fun threadBubbleColors(hex: String?, outgoing: Boolean): BubbleColors =
    if (LocalThreadSurface.current.isOverPhoto) {
        glassBubbleColors(hex) ?: plainVoiceColors()
    } else {
        profileBubbleColors(hex) ?: defaultBubbleColors(outgoing)
    }
