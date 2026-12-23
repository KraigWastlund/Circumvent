package com.ktw.circumvent.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import com.ktw.circumvent.util.RgbColor

data class BubbleColors(val fill: Color, val text: Color)

/**
 * A bubble in the sender's profile color, with black or white text, whichever reads better.
 * The same in light and dark mode. Null when there is no valid color.
 */
fun profileBubbleColors(hex: String?): BubbleColors? {
    val rgb = hex?.let(RgbColor::parse) ?: return null
    return BubbleColors(
        fill = Color(rgb.red, rgb.green, rgb.blue),
        text = if (rgb.prefersDarkText) Color.Black else Color.White,
    )
}

/** For a sender whose color isn't known. */
@Composable
fun defaultBubbleColors(outgoing: Boolean): BubbleColors = with(MaterialTheme.colorScheme) {
    if (outgoing) BubbleColors(primaryContainer, onPrimaryContainer) else BubbleColors(surfaceVariant, onSurface)
}
