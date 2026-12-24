package com.ktw.circumvent.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

// Phones with animations turned off skip straight to the end of all of these.

/**
 * Grows and shrinks smoothly when what's inside gets another height, so the messages above glide
 * instead of jumping. Starts at the height it has when it comes on screen. Doesn't clip.
 */
@Composable
internal fun Modifier.animatedHeight(): Modifier {
    val scope = rememberCoroutineScope()
    val height = remember { AnimatedHeight(scope) }
    return layout { measurable, constraints ->
        val content = measurable.measure(constraints)
        layout(content.width, height.toward(content.height)) { content.placeRelative(0, 0) }
    }
}

private class AnimatedHeight(private val scope: CoroutineScope) {
    private var target = 0
    private var current: Animatable<Float, *>? = null

    /** The height to have in this frame, on the way to [height]. */
    fun toward(height: Int): Int {
        val animated = current ?: Animatable(height.toFloat()).also {
            current = it
            target = height
        }
        if (height != target) {
            target = height
            scope.launch {
                animated.animateTo(height.toFloat(), spring(stiffness = Spring.StiffnessMediumLow))
            }
        }
        return animated.value.roundToInt().coerceAtLeast(0)
    }
}

/**
 * Pops a reaction in, making room for it next to the others, and bumps it when [count] goes up.
 * @param isNew False for one that was already there when the message came on screen.
 */
@Composable
internal fun Modifier.reactionPop(count: Int, isNew: Boolean): Modifier {
    val scale = remember { Animatable(if (isNew) 0f else 1f) }
    val seen = remember { SeenCount(count) }
    LaunchedEffect(count) {
        val wentUp = count > seen.count
        seen.count = count
        if (wentUp) scale.animateTo(1.2f, spring(stiffness = Spring.StiffnessMedium))
        scale.animateTo(1f, spring(Spring.DampingRatioMediumBouncy, Spring.StiffnessMediumLow))
    }
    return layout { measurable, constraints ->
        val content = measurable.measure(constraints)
        val width = (content.width * scale.value.coerceIn(0f, 1f)).roundToInt()
        layout(width, content.height) { content.placeRelative((width - content.width) / 2, 0) }
    }.graphicsLayer {
        scaleX = scale.value
        scaleY = scale.value
        val shown = scale.value.coerceIn(0f, 1f)
        alpha = shown
        // From its top edge while its row is still low, so it doesn't cover the line below.
        transformOrigin = TransformOrigin(0.5f, 0.5f * shown * shown)
    }
}

private class SeenCount(var count: Int)
