package com.ktw.circumvent.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.ui.theme.DarkColors
import com.ktw.circumvent.ui.theme.LightColors
import com.ktw.circumvent.util.RgbColor
import com.ktw.circumvent.util.ThreadGlass

/** What a piece of the chat is drawn on. */
internal enum class ThreadSurface {
    /** The normal chat, without a background photo. */
    PLAIN,

    /** Directly on the chat's background photo. */
    PHOTO,

    /** Inside a see-through message on the background photo. */
    PANEL,
    ;

    val isOverPhoto: Boolean get() = this != PLAIN

    /** For what is inside a message on this surface. */
    val inside: ThreadSurface get() = if (isOverPhoto) PANEL else PLAIN
}

internal val LocalThreadSurface = compositionLocalOf { ThreadSurface.PLAIN }

internal val ColorScheme.isDark: Boolean get() = background.luminance() < 0.5f

/**
 * The colors in a chat with a background photo: black or white text, and see-through instead of
 * solid `surfaceVariant` fills. Text in either is readable on them over any photo.
 */
internal fun ColorScheme.overPhoto(): ColorScheme {
    val ink = if (isDark) Color.White else Color.Black
    return copy(
        onSurface = ink,
        onSurfaceVariant = ink.copy(alpha = ThreadGlass.CAPTION_OPACITY.toFloat()),
        surfaceVariant = panelColor(),
    )
}

/** See-through backing for a message, lightly tinted with the sender's color if there is one. */
internal fun ColorScheme.panelColor(tint: RgbColor? = null): Color {
    val base = tint?.let { ThreadStyleColors.noteCard(it, surfaceContainer.toRgb()) } ?: background.toRgb()
    return ThreadGlass.panel(base, isDark).toColor().copy(alpha = ThreadGlass.PANEL_OPACITY.toFloat())
}

/** The message box and the buttons next to it. A background photo shows through a little. */
internal fun composerFill(dark: Boolean): Color =
    (if (dark) DarkColors else LightColors).surfaceVariant.copy(alpha = ThreadGlass.COMPOSER_OPACITY.toFloat())

@Composable
internal fun composerFill(): Color = with(MaterialTheme.colorScheme) {
    if (LocalThreadSurface.current.isOverPhoto) composerFill(isDark) else surfaceVariant
}

/** Switches the messages and the message box to their see-through look. */
@Composable
internal fun ThreadOnBackground(hasPhoto: Boolean, content: @Composable () -> Unit) {
    val plain = MaterialTheme.colorScheme
    val scheme = remember(plain, hasPhoto) { if (hasPhoto) plain.overPhoto() else plain }
    // Not one or the other around [content]: that would close the keyboard when someone sets a photo.
    MaterialTheme(colorScheme = scheme) {
        CompositionLocalProvider(
            LocalThreadSurface provides if (hasPhoto) ThreadSurface.PHOTO else ThreadSurface.PLAIN,
            LocalContentColor provides if (hasPhoto) scheme.onSurface else LocalContentColor.current,
            content = content,
        )
    }
}

/**
 * Backs small print that is directly on the background photo; does nothing elsewhere. Colored text,
 * such as errors, needs an [opaque] one.
 */
@Composable
internal fun Modifier.photoChip(opaque: Boolean = false): Modifier {
    if (LocalThreadSurface.current != ThreadSurface.PHOTO) return this
    val fill = with(MaterialTheme.colorScheme) { if (opaque) background else surfaceVariant }
    return background(fill, RoundedCornerShape(10.dp)).padding(horizontal = 8.dp, vertical = 3.dp)
}

/** A light tint behind the message box, down to the bottom of the screen. Only over a photo. */
@Composable
internal fun Modifier.composerBar(): Modifier {
    if (!LocalThreadSurface.current.isOverPhoto) return this
    val tint = MaterialTheme.colorScheme.background.copy(alpha = ThreadGlass.BAR_OPACITY.toFloat())
    // Nothing is below the message box but the phone's own bar and the keyboard.
    return drawBehind { drawRect(tint, size = size.copy(height = size.height + 1000.dp.toPx())) }
}

/** Keeps a button next to the message box easy to see over any photo. */
@Composable
internal fun Modifier.composerButtonBacking(): Modifier {
    if (!LocalThreadSurface.current.isOverPhoto) return this
    val fill = composerFill()
    return drawBehind { drawCircle(fill, radius = 20.dp.toPx()) }
}
