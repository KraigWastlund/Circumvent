package com.ktw.circumvent.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.random.Random

/** What a message with an effect needs to play it. Null for messages without one. */
internal class RowEffect(private val effects: MessageEffects, private val message: Message) {
    val messageId: String get() = message.id
    val isPlaying: Boolean get() = effects.playing?.messageId == message.id

    /** In invisible ink, and not tapped yet. */
    val isHidden: Boolean get() = effects.isHidden(message)
    val isInk: Boolean get() = message.effect == MessageEffect.INVISIBLE_INK
    val state: MessageEffects get() = effects

    /** Marks the message, also when animations are off. */
    val symbol: String get() = message.effect?.symbol.orEmpty()

    /** For TalkBack. */
    val description: String get() = "Has ${message.effect?.label} effect"

    val tapLabel: String get() = if (!isInk) "Play effect" else if (isHidden) "Show message" else "Hide message"

    fun tap() = effects.tapped(message, animationsAreOn())

    companion object {
        /** What TalkBack says instead of the hidden words. */
        const val HIDDEN_TEXT = "Hidden message in invisible ink"

        fun of(effects: MessageEffects, message: Message): RowEffect? =
            if (message.effect == null || message.isDeleted) null else RowEffect(effects, message)
    }
}

/**
 * Goes on the message's bubble or card. Moves it for Shout and Slam, and tells the others where it is.
 * @param side Where the bubble touches the side of the chat: 0 at the left, 1 at the right.
 */
@Composable
internal fun Modifier.effectMotion(effect: RowEffect?, side: Float = 0.5f): Modifier {
    if (effect == null || !effect.isPlaying) return this
    val effects = effect.state
    val windowWidth = LocalWindowInfo.current.containerSize.width
    DisposableEffect(effects, effect.messageId) { onDispose { effects.target = null } }
    return onGloballyPositioned { effects.target = it.boundsInRoot().takeUnless(Rect::isEmpty) }.graphicsLayer {
        val play = effects.playing ?: return@graphicsLayer
        val fits = if (size.width > 0) windowWidth * 0.94f / size.width else 1f
        val motion = EffectMotion.bubble(play.effect, effects.time, maxScale = fits.coerceIn(1.06f, 1.6f))
        scaleX = motion.scale
        scaleY = motion.scale
        translationX = motion.shiftDp.dp.toPx()
        alpha = motion.alpha
        transformOrigin = TransformOrigin(side, 0.5f)
    }
}

/** Goes on the messages as a whole: Boom and Slam shake them. */
internal fun Modifier.effectShake(effects: MessageEffects): Modifier = graphicsLayer {
    val play = effects.playing
    translationX = if (play == null) 0f else EffectMotion.shakeDp(play.effect, effects.time).dp.toPx()
}

/** Goes on the words. Covers them with dots until the message is tapped, also for TalkBack. */
@Composable
internal fun Modifier.invisibleInk(effect: RowEffect?, color: Color): Modifier {
    if (effect == null || !effect.isInk) return this
    val isHidden = effect.isHidden
    val shown by animateFloatAsState(if (isHidden) 0f else 1f, tween(450), label = "ink")
    val drift = if (isHidden) {
        rememberInfiniteTransition(label = "ink").animateFloat(
            0f, 1f, infiniteRepeatable(tween(4_000, easing = LinearEasing)), label = "ink",
        )
    } else {
        null
    }
    val spoken = if (isHidden) Modifier.clearAndSetSemantics { contentDescription = RowEffect.HIDDEN_TEXT } else Modifier
    return then(spoken)
        .drawWithCache {
            val random = Random(effect.messageId.hashCode())
            val spacing = 4.5.dp.toPx()
            val count = (size.width * size.height / (spacing * spacing)).toInt().coerceIn(30, 900)
            val dots = List(count) {
                Offset(random.nextFloat() * size.width, random.nextFloat() * size.height) to random.nextFloat()
            }
            val radius = 1.3.dp.toPx()
            onDrawWithContent {
                if (shown > 0f) drawContent()
                if (shown < 1f) {
                    val time = drift?.value ?: 0f
                    dots.forEach { (at, phase) ->
                        // Whole turns, so nothing jumps when the time starts over.
                        val glow = abs(sin(PI.toFloat() * (2 * time + phase)))
                        drawCircle(color, radius, at, (0.25f + 0.65f * glow) * (1 - shown))
                    }
                }
            }
        }
        .graphicsLayer { alpha = shown }
}
