package com.ktw.circumvent.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

internal val SLIDE_TO_CANCEL = 110.dp

/** What [HoldToRecordButton] controls: hold to record, lift to send, slide away to cancel. */
interface HoldToRecord {
    /** How long a touch must last to start. A shorter one is a [tap]. */
    val holdDelayMs: Long get() = 0

    /** How far the finger slid towards Cancel, in pixels. */
    val slid: Float

    /** Recording under a finger. */
    val isHeld: Boolean

    /** Shown above the message box for a moment. */
    var hint: String?

    /** The [hint] on how to record, after a touch that was too short. */
    var holdHint: String

    fun tap() = Unit
    fun start(held: Boolean)
    fun slide(distance: Float, cancelDistance: Float)

    /** The finger was lifted. */
    fun release()

    /** The phone ended the touch, not the finger. */
    fun loseTouch()
}

/** Tap to start, or in Live Mode [HoldToRecordButton]. */
@Composable
fun RecordButton(target: HoldToRecord, isLiveMode: Boolean, icon: ImageVector, label: String) {
    if (isLiveMode) return HoldToRecordButton(target, icon, label)
    IconButton(onClick = { target.start(held = false) }, modifier = Modifier.composerButtonBacking()) {
        Icon(icon, contentDescription = label, tint = MaterialTheme.colorScheme.primary)
    }
}

@Composable
private fun HoldToRecordButton(target: HoldToRecord, icon: ImageVector, label: String) {
    val isHeld = target.isHeld
    val scale by animateFloatAsState(if (isHeld) 1.2f else 1f, label = "record")
    val cancelDistance = with(LocalDensity.current) { SLIDE_TO_CANCEL.toPx() }
    // Towards the start of the row.
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) 1 else -1
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(48.dp)
            .composerButtonBacking()
            .semantics {
                contentDescription = label
                role = Role.Button
                // TalkBack can't hold; there it's a tap, and Send.
                onClick("record") {
                    target.start(held = false)
                    true
                }
            }
            .pointerInput(target, cancelDistance, direction) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    if (target.holdDelayMs > 0) {
                        val isLifted = withTimeoutOrNull(target.holdDelayMs) { awaitLift(down) {} }
                        if (isLifted == true) target.tap()
                        if (isLifted != null) return@awaitEachGesture
                    }
                    target.start(held = true)
                    var isLifted = false
                    try {
                        isLifted = awaitLift(down) { target.slide(it * direction, cancelDistance) }
                    } finally {
                        if (isLifted) target.release() else target.loseTouch()
                    }
                }
            }
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .background(
                if (isHeld) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.error.copy(alpha = 0f),
                CircleShape,
            ),
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = if (isHeld) MaterialTheme.colorScheme.onError else MaterialTheme.colorScheme.primary,
        )
    }
}

/** False when the phone takes the touch away. [onMove] gets how far the finger is to the right of [down]. */
private suspend fun AwaitPointerEventScope.awaitLift(down: PointerInputChange, onMove: (Float) -> Unit): Boolean {
    while (true) {
        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: return false
        if (!change.pressed) {
            // A touch that the phone takes away ends already consumed.
            val isLifted = !change.isConsumed
            change.consume()
            return isLifted
        }
        change.consume()
        onMove(change.position.x - down.position.x)
    }
}

/** Fades as the finger gets closer to cancelling. */
@Composable
internal fun SlideHint(target: HoldToRecord, modifier: Modifier = Modifier) {
    val cancelDistance = with(LocalDensity.current) { SLIDE_TO_CANCEL.toPx() }
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier.graphicsLayer { alpha = 1f - 0.7f * (target.slid / cancelDistance).coerceIn(0f, 1f) },
    ) {
        Icon(
            Icons.AutoMirrored.Filled.KeyboardArrowLeft,
            contentDescription = null,
            tint = color,
            modifier = Modifier.size(18.dp),
        )
        Text(
            "Slide to cancel",
            style = MaterialTheme.typography.labelMedium,
            color = color,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
