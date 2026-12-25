package com.ktw.circumvent.ui

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.ktw.circumvent.util.SentTimeSwipe
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.min

/** Room for "11:48 PM" at the normal text size, also with its backing over a photo. */
private val SentTimeWidth = 72.dp

/** How far the chat is pulled to the side to show when each message was sent, like iMessage. */
internal class ThreadTimeReveal(
    private val scope: CoroutineScope,
    /** The room the times need, in pixels. */
    val width: Float,
    /** -1 when the messages move to the left, 1 in right-to-left languages. */
    val direction: Float,
) {
    /** Read it only while drawing, so dragging doesn't recompose the messages. */
    var offset by mutableFloatStateOf(0f)
        private set

    val isShowing by derivedStateOf { offset > 0f }

    private var hiding: Job? = null

    /** @return How far the messages already are, when they are caught on their way back. */
    fun grab(): Float {
        hiding?.cancel()
        return min(offset, width)
    }

    fun drag(pulled: Float) {
        offset = SentTimeSwipe.offset(pulled, width)
    }

    fun release() {
        hiding?.cancel()
        hiding = scope.launch {
            animate(offset, 0f, animationSpec = spring(stiffness = Spring.StiffnessMediumLow)) { value, _ ->
                offset = value.coerceAtLeast(0f)
            }
        }
    }
}

@Composable
internal fun rememberThreadTimeReveal(): ThreadTimeReveal {
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) 1f else -1f
    return remember(scope, density, direction) {
        // Not in sp: Android enlarges big sizes less than small text.
        ThreadTimeReveal(scope, with(density) { SentTimeWidth.toPx() * fontScale }, direction)
    }
}

/**
 * Goes on the message list. Scrolling, and what has a sideways drag of its own (voice messages),
 * see each touch first; when they take it, the times stay hidden.
 */
@Composable
internal fun Modifier.revealsSentTimes(reveal: ThreadTimeReveal, enabled: Boolean): Modifier {
    val isEnabled by rememberUpdatedState(enabled)
    return pointerInput(reveal) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            var start: Float
            while (true) {
                val event = awaitPointerEvent()
                val touch = event.changes.singleOrNull()
                if (touch == null || touch.id != down.id || !touch.pressed || touch.isConsumed) return@awaitEachGesture
                val moved = touch.position - down.position
                if (abs(moved.x) <= viewConfiguration.touchSlop && abs(moved.y) <= viewConfiguration.touchSlop) continue
                if (!isEnabled || !SentTimeSwipe.starts(moved.x * reveal.direction, moved.y)) return@awaitEachGesture
                touch.consume()
                // From where the finger is now, so the messages don't jump.
                start = touch.position.x
                break
            }
            val before = reveal.grab()
            try {
                while (true) {
                    // Ahead of the list and the messages, so they don't scroll, open or show the menu.
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    event.changes.forEach { it.consume() }
                    val touch = event.changes.firstOrNull { it.id == down.id }
                    if (touch == null || !touch.pressed) break
                    reveal.drag(before + (touch.position.x - start) * reveal.direction)
                }
            } finally {
                reveal.release()
            }
        }
    }
}

/**
 * A row of the chat that moves with the drag and shows its time in the space that opens up. Its size
 * and place in the list stay the same.
 *
 * @param time Null for rows that only move along.
 * @param spokenTime Read by TalkBack after the message, as the time can't be seen without the drag.
 */
@Composable
internal fun SentTimeRow(
    reveal: ThreadTimeReveal,
    time: String?,
    spokenTime: String?,
    content: @Composable () -> Unit,
) {
    Box(Modifier.fillMaxWidth()) {
        Box(Modifier.fillMaxWidth().graphicsLayer { translationX = reveal.offset * reveal.direction }) { content() }
        if (time != null && reveal.isShowing) {
            Text(
                time,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                softWrap = false,
                modifier = Modifier
                    // The row doesn't get taller for it.
                    .matchParentSize()
                    .wrapContentSize(Alignment.CenterEnd, unbounded = true)
                    .graphicsLayer {
                        translationX = (reveal.offset - reveal.width) * reveal.direction
                        alpha = min(1f, reveal.offset / reveal.width)
                    }
                    .clearAndSetSemantics {}
                    .photoChip(),
            )
        }
        if (spokenTime != null) {
            Box(Modifier.align(Alignment.BottomEnd).size(44.dp, 12.dp).semantics { contentDescription = spokenTime })
        }
    }
}
