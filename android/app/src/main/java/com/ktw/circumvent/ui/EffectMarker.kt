package com.ktw.circumvent.ui

import android.graphics.Paint
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.emoji2.text.EmojiCompat
import com.ktw.circumvent.model.MessageEffect

// The small symbol on messages that have an effect, so people know there is something to tap.

/** Shows newer emoji only where the phone can: with its own font or the one that emoji2 downloads. */
internal object EffectSymbols {
    private val inPhoneFont = mutableMapOf<String, Boolean>()
    private var isListening = false

    /** Snapshot state, so symbols on screen change once the font is there. */
    private var hasDownloadedFont by mutableStateOf(false)

    fun of(effect: MessageEffect): String {
        val older = effect.olderEmoji ?: return effect.emoji
        val isShown = inPhoneFont.getOrPut(effect.emoji) { Paint().hasGlyph(effect.emoji) } || isDownloaded(effect.emoji)
        return if (isShown) effect.emoji else older
    }

    private fun isDownloaded(emoji: String): Boolean {
        // Not on phones without Google Play services.
        if (!EmojiCompat.isConfigured()) return false
        val compat = EmojiCompat.get()
        if (!isListening) {
            isListening = true
            compat.registerInitCallback(object : EmojiCompat.InitCallback() {
                override fun onInitialized() {
                    hasDownloadedFont = true
                }
            })
        }
        return hasDownloadedFont && compat.getEmojiMatch(emoji, Int.MAX_VALUE) == EmojiCompat.EMOJI_SUPPORTED
    }
}

/** What this phone shows for the effect. */
internal val MessageEffect.symbol: String get() = EffectSymbols.of(this)

private val MarkerSize = 18.dp

/** Larger would get in the way of what is around the bubble. */
private val MaxMarkerSize = 22.dp

/** Least space at the sides between the edge of a bubble or card and its words. */
private val TextMargin = 12.dp

/** How far the marker sticks out of the corner of a bubble or card. */
internal val EffectMarkerOverhang = MarkerSize - TextMargin

/** The effect's symbol in a small circle, which keeps it visible on every bubble color and photo. */
@Composable
private fun EffectMarker(effect: RowEffect, modifier: Modifier = Modifier) {
    val density = LocalDensity.current
    val size = with(density) { MarkerSize.value.sp.toDp() }.coerceIn(MarkerSize, MaxMarkerSize)
    val scheme = MaterialTheme.colorScheme
    Box(
        modifier
            .size(size)
            .background(scheme.surface, CircleShape)
            .border(0.5.dp, scheme.onSurface.copy(alpha = 0.2f), CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        val fontSize = with(density) { (size * 0.6f).toSp() }
        Text(effect.symbol, style = TextStyle(fontSize = fontSize, lineHeight = fontSize * 1.2f), softWrap = false)
    }
}

/**
 * A bubble or card with the marker of its [effect] on the bottom right corner. The marker stays
 * inside the margin around the words and sticks out of the corner for the rest. Tapping it does the
 * same as tapping the message.
 * @param modifier For the message together with its marker.
 * @param content The bubble or card; has to use the modifier it is given.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun WithEffectMarker(
    effect: RowEffect?,
    onLongPress: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable (Modifier) -> Unit,
) {
    if (effect == null) {
        content(modifier)
        return
    }
    Box(modifier, propagateMinConstraints = true) {
        content(Modifier)
        // The message itself is the one button for TalkBack, which says there is an effect.
        Box(Modifier.matchParentSize().clearAndSetSemantics {}) {
            EffectMarker(
                effect,
                Modifier
                    .align(Alignment.BottomEnd)
                    // Its inner corner stays at the margin when it is larger.
                    .layout { measurable, constraints ->
                        val marker = measurable.measure(constraints)
                        val margin = TextMargin.roundToPx()
                        layout(margin, margin) { marker.placeRelative(0, 0) }
                    }
                    .focusProperties { canFocus = false }
                    .combinedClickable(
                        interactionSource = null,
                        indication = null,
                        onClick = effect::tap,
                        onLongClick = onLongPress,
                    ),
            )
        }
    }
}

/**
 * For styles without a bubble: the marker right after the words, which make room for it. [modifier]
 * takes the touches of both.
 */
@Composable
internal fun WithEffectMarkerBeside(effect: RowEffect?, modifier: Modifier, words: @Composable (Modifier) -> Unit) {
    if (effect == null) {
        words(modifier)
        return
    }
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.Bottom) {
        words(Modifier.weight(1f, fill = false))
        EffectMarker(effect, Modifier.clearAndSetSemantics {})
    }
}
