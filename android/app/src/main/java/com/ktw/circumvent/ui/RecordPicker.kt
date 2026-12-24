package com.ktw.circumvent.ui

import android.os.SystemClock
import android.view.accessibility.AccessibilityManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.PermCameraMic
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.ktw.circumvent.data.ComposerLayout
import com.ktw.circumvent.data.Labs
import kotlin.math.abs
import kotlin.math.roundToInt

private const val LABEL = "Record voice or video message"
private const val PICK_HINT = "Hold the button, slide up to the mic or camera, release to send."

private val CHOICE_SIZE = 56.dp

/** Between the button and the two above it. */
private val CHOICE_GAP = 12.dp

/** Around the two, for their shadow and for the one that grows. */
private val CHOICE_MARGIN = 12.dp

/** The sizes that [RecordPicker] needs, in pixels. */
class PickerSizes(val choice: Float, val gap: Float, val cancelDistance: Float) {
    constructor(density: Density) : this(
        with(density) { CHOICE_SIZE.toPx() },
        with(density) { CHOICE_GAP.toPx() },
        with(density) { SLIDE_TO_CANCEL.toPx() },
    )
}

/**
 * The one button of [ComposerLayout.FOUR_BUTTONS], which opens into the microphone and the camera above it.
 * In Live Mode: hold, slide onto one to record, lift to send, slide away to cancel. Otherwise tap, and tap one.
 * What is recorded and sent is up to [voice] and [video], as with their own buttons.
 */
@Stable
class RecordPicker(
    private val voice: HoldToRecord,
    private val video: HoldToRecord,
    val isLiveMode: Boolean,
    private val now: () -> Long = SystemClock::uptimeMillis,
) {
    enum class Choice { VOICE, VIDEO }

    enum class Phase {
        CLOSED,

        /** Opened by a tap, and waits for another one. */
        OPEN,

        /** The finger is down, and hasn't chosen yet. */
        HELD,

        /** The finger is down, and chose [choice]. */
        CHOSEN,
    }

    var phase by mutableStateOf(Phase.CLOSED)
        private set

    /** What the finger is on, or chose. */
    var choice by mutableStateOf<Choice?>(null)
        private set

    /** Not after the recording was cancelled or sent under the finger. */
    val isShown: Boolean
        get() = phase == Phase.OPEN || phase == Phase.HELD || (phase == Phase.CHOSEN && target?.isHeld == true)

    private val target: HoldToRecord?
        get() = when (choice) {
            Choice.VOICE -> voice
            Choice.VIDEO -> video
            null -> null
        }
    private var choiceSince = 0L
    private var position = 0f
    private var chosenAt = 0f
    private var dismissedAt: Long? = null

    init {
        voice.holdHint = PICK_HINT
        video.holdHint = PICK_HINT
    }

    /** Opens, or closes again. */
    fun tap() {
        // The same tap already closed it, by being outside of the two buttons.
        val isSameTap = dismissedAt?.let { now() - it < SAME_TAP_MS } == true
        dismissedAt = null
        if (phase == Phase.OPEN || isSameTap) return close()
        clearHints()
        phase = Phase.OPEN
    }

    /** One of the two was tapped. */
    fun choose(choice: Choice) {
        if (phase != Phase.OPEN) return
        close()
        (if (choice == Choice.VOICE) voice else video).start(held = false)
    }

    /** A touch somewhere else. */
    fun dismiss() {
        if (phase != Phase.OPEN) return
        close()
        dismissedAt = now()
    }

    fun close() {
        phase = Phase.CLOSED
        choice = null
    }

    fun press() {
        clearHints()
        choice = null
        phase = Phase.HELD
    }

    /**
     * Where the finger is, in pixels: [towardsStart] of the button's middle, and [above] its top edge.
     * Resting on one of the two for [REST_MS] chooses it, so that one can be crossed to reach the other.
     */
    fun move(towardsStart: Float, above: Float, time: Long, sizes: PickerSizes) {
        position = towardsStart
        when (phase) {
            Phase.HELD -> {
                val over = choiceAt(towardsStart, above, sizes)
                if (over != choice) {
                    choice = over
                    choiceSince = time
                } else if (over != null && time - choiceSince >= REST_MS) {
                    chooseHeld()
                }
            }
            Phase.CHOSEN -> target?.slide(towardsStart - chosenAt, sizes.cancelDistance)
            else -> Unit
        }
    }

    /** How long after [time] a finger that doesn't move has chosen. Null when it isn't on either one. */
    fun msUntilChosen(time: Long): Long? =
        if (phase == Phase.HELD && choice != null) (REST_MS - (time - choiceSince)).coerceAtLeast(1) else null

    /** After [msUntilChosen]. */
    fun chooseHeld() {
        if (phase != Phase.HELD) return
        val target = target ?: return
        chosenAt = position
        phase = Phase.CHOSEN
        target.start(held = true)
    }

    /** The finger was lifted. */
    fun lift() {
        val target = target
        val before = phase
        close()
        if (before == Phase.CHOSEN) target?.release() else if (before == Phase.HELD) voice.hint = PICK_HINT
    }

    /** The phone ended the touch, not the finger. */
    fun loseTouch() {
        val target = target.takeIf { phase == Phase.CHOSEN }
        close()
        target?.loseTouch()
    }

    private fun clearHints() {
        voice.hint = null
        video.hint = null
    }

    companion object {
        const val REST_MS = 120L
        private const val SAME_TAP_MS = 400L

        /** A bit more than what is drawn, as the finger covers it. */
        internal fun choiceAt(towardsStart: Float, above: Float, sizes: PickerSizes): Choice? = when {
            above < sizes.gap / 2 || above > sizes.gap + sizes.choice * 1.5f -> null
            abs(towardsStart) > sizes.choice * 1.2f -> null
            towardsStart > 0 -> Choice.VOICE
            else -> Choice.VIDEO
        }
    }
}

/** Null when the two have their own buttons: by choice in Settings > Labs, or because the phone has only one. */
@Composable
fun rememberRecordPicker(voice: VoiceControls?, video: VideoClipControls?): RecordPicker? {
    val context = LocalContext.current
    return remember(voice, video) {
        if (voice == null || video == null || Labs.of(context)[Labs.composerLayout] != ComposerLayout.FOUR_BUTTONS) {
            null
        } else {
            RecordPicker(voice, video, voice.isLiveMode)
        }
    }
}

@Composable
fun RecordPickerButton(picker: RecordPicker) {
    DisposableEffect(picker) {
        onDispose { picker.close() }
    }
    Box {
        if (picker.isLiveMode) HeldPickerButton(picker) else TappedPickerButton(picker)
        if (picker.isShown) PickerPopup(picker)
    }
}

@Composable
private fun TappedPickerButton(picker: RecordPicker) =
    IconButton(onClick = picker::tap, modifier = Modifier.composerButtonBacking()) {
        Icon(Icons.Filled.PermCameraMic, contentDescription = LABEL, tint = MaterialTheme.colorScheme.primary)
    }

@Composable
private fun HeldPickerButton(picker: RecordPicker) {
    val density = LocalDensity.current
    val sizes = remember(density) { PickerSizes(density) }
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) 1 else -1
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(48.dp)
            .composerButtonBacking()
            .semantics {
                contentDescription = LABEL
                role = Role.Button
                // TalkBack can't hold and slide; there it's a tap, one of the two, and Send.
                onClick("choose voice or video") {
                    picker.tap()
                    true
                }
            }
            .pointerInput(picker, sizes, direction) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    picker.press()
                    var isLifted = false
                    try {
                        var time = down.uptimeMillis
                        while (true) {
                            val rest = picker.msUntilChosen(time)
                            val event = if (rest == null) awaitPointerEvent() else withTimeoutOrNull(rest) { awaitPointerEvent() }
                            if (event == null) {
                                picker.chooseHeld()
                                continue
                            }
                            val change = event.changes.firstOrNull { it.id == down.id } ?: break
                            if (!change.pressed) {
                                // A touch that the phone takes away ends already consumed.
                                isLifted = !change.isConsumed
                                change.consume()
                                break
                            }
                            change.consume()
                            time = change.uptimeMillis
                            val fromMiddle = change.position.x - size.width / 2f
                            picker.move(fromMiddle * direction, above = -change.position.y, time, sizes)
                        }
                    } finally {
                        if (isLifted) picker.lift() else picker.loseTouch()
                    }
                }
            },
    ) {
        Icon(Icons.Filled.PermCameraMic, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
    }
}

/** The microphone and the camera. While one is recording, only that one, still under the finger. */
@Composable
private fun PickerPopup(picker: RecordPicker) {
    val density = LocalDensity.current
    val context = LocalContext.current
    val position = remember(density) {
        AboveButton(with(density) { (CHOICE_GAP - CHOICE_MARGIN).roundToPx() })
    }
    val isTapped = picker.phase == RecordPicker.Phase.OPEN
    // TalkBack only reaches what has the focus. For others that would close the keyboard.
    val takesFocus = remember(isTapped) {
        isTapped && context.getSystemService(AccessibilityManager::class.java)?.isTouchExplorationEnabled == true
    }
    BackHandler(enabled = isTapped, onBack = picker::close)
    Popup(
        popupPositionProvider = position,
        onDismissRequest = picker::dismiss,
        properties = PopupProperties(focusable = takesFocus, dismissOnClickOutside = isTapped),
    ) {
        val growth = remember { Animatable(0.8f) }
        LaunchedEffect(Unit) { growth.animateTo(1f) }
        val isChosen = picker.phase == RecordPicker.Phase.CHOSEN
        Surface(
            shape = CircleShape,
            color = if (isChosen) Color.Transparent else MaterialTheme.colorScheme.surfaceContainerHighest,
            shadowElevation = if (isChosen) 0.dp else 6.dp,
            modifier = Modifier.padding(CHOICE_MARGIN).graphicsLayer {
                scaleX = growth.value
                scaleY = growth.value
            },
        ) {
            Row {
                ChoiceButton(picker, RecordPicker.Choice.VOICE, Icons.Filled.Mic, "Record voice message")
                ChoiceButton(picker, RecordPicker.Choice.VIDEO, Icons.Filled.Videocam, "Record video message")
            }
        }
    }
}

@Composable
private fun ChoiceButton(picker: RecordPicker, choice: RecordPicker.Choice, icon: ImageVector, label: String) {
    val scheme = MaterialTheme.colorScheme
    val isOn = picker.choice == choice
    val isRecording = isOn && picker.phase == RecordPicker.Phase.CHOSEN
    val scale by animateFloatAsState(if (isOn) 1.1f else 1f, label = "choice")
    // Keeps the place of the other one empty, so that nothing moves under the finger.
    if (!isOn && picker.phase == RecordPicker.Phase.CHOSEN) return Box(Modifier.size(CHOICE_SIZE))
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(CHOICE_SIZE)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .padding(4.dp)
            .clip(CircleShape)
            .background(
                when {
                    isRecording -> scheme.error
                    isOn -> scheme.primary
                    else -> Color.Transparent
                },
            )
            .clickable(role = Role.Button) { picker.choose(choice) },
    ) {
        Icon(
            icon,
            contentDescription = label,
            tint = when {
                isRecording -> scheme.onError
                isOn -> scheme.onPrimary
                else -> scheme.primary
            },
        )
    }
}

/** Centered above the button, [gap] pixels away. */
private class AboveButton(private val gap: Int) : PopupPositionProvider {
    override fun calculatePosition(
        anchorBounds: IntRect,
        windowSize: IntSize,
        layoutDirection: LayoutDirection,
        popupContentSize: IntSize,
    ) = IntOffset(
        (anchorBounds.left + anchorBounds.width / 2f - popupContentSize.width / 2f).roundToInt(),
        anchorBounds.top - gap - popupContentSize.height,
    )
}
