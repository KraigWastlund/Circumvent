package com.ktw.circumvent.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.ktw.circumvent.data.SavedVoiceSettings
import com.ktw.circumvent.data.VoiceRecorder
import com.ktw.circumvent.data.VoiceRecording
import com.ktw.circumvent.util.MediaDuration
import kotlinx.coroutines.delay

private val SLIDE_TO_CANCEL = 110.dp
private const val HOLD_HINT = "Hold the mic to record, release to send."

/** What the microphone button, the recording bar and Send do in the open chat. */
@Stable
class VoiceControls(val recorder: VoiceRecorder, val isLiveMode: Boolean) {
    /** Shown above the message box for a moment. */
    var hint by mutableStateOf<String?>(null)
    var needsPermission by mutableStateOf(false)

    /** How far the finger slid from the microphone towards Cancel, in pixels. */
    var slid by mutableFloatStateOf(0f)
        private set

    internal var hasPermission: () -> Boolean = { false }
    internal var askPermission: () -> Unit = {}
    internal var vibrate: () -> Unit = {}
    internal var onRecorded: (VoiceRecording) -> Unit = {}
    internal var onError: (String) -> Unit = {}

    fun start(held: Boolean) {
        if (recorder.isActive) return
        hint = null
        slid = 0f
        when {
            !hasPermission() -> askPermission()
            recorder.start(held) -> vibrate()
            else -> onError("Couldn't start recording. A call or another app may be using the microphone.")
        }
    }

    internal fun onPermissionAnswer(isGranted: Boolean) = when {
        !isGranted -> needsPermission = true
        // The question ended the hold.
        isLiveMode -> hint = HOLD_HINT
        else -> start(held = false)
    }

    fun slide(distance: Float, cancelDistance: Float) {
        if (!recorder.isHeld) return
        slid = distance.coerceAtLeast(0f)
        if (slid < cancelDistance) return
        recorder.cancel()
        vibrate()
        hint = "Recording cancelled"
    }

    /** The finger was lifted. Does nothing if the recording was cancelled or paused meanwhile. */
    fun release() {
        if (recorder.isHeld) send()
    }

    /** The phone ended the touch, not the finger. */
    fun loseTouch() {
        if (recorder.isHeld) recorder.interrupt()
    }

    fun send() {
        val wasHeld = recorder.isHeld
        when (val result = recorder.finish()) {
            is VoiceRecorder.Result.Recorded -> onRecorded(result.recording)
            VoiceRecorder.Result.TooShort -> hint = if (wasHeld) HOLD_HINT else "Too short to send."
            VoiceRecorder.Result.Failed -> onError("Couldn't save that recording. Your phone may be out of space.")
        }
    }
}

/** Also pauses when the app leaves the screen, and cancels when the chat closes. Null without a microphone. */
@Composable
fun rememberVoiceControls(
    recorder: VoiceRecorder,
    onRecorded: (VoiceRecording) -> Unit,
    onError: (String) -> Unit,
): VoiceControls? {
    val context = LocalContext.current
    val activity = LocalActivity.current
    val haptics = LocalHapticFeedback.current
    val controls = remember(recorder) { VoiceControls(recorder, SavedVoiceSettings(context).isLiveMode) }
    val permission = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
        controls::onPermissionAnswer,
    )
    controls.hasPermission = {
        ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    }
    // Once it was refused for good, Android answers no by itself.
    controls.askPermission = { permission.launch(Manifest.permission.RECORD_AUDIO) }
    controls.vibrate = { haptics.performHapticFeedback(HapticFeedbackType.LongPress) }
    controls.onRecorded = onRecorded
    controls.onError = onError

    // Turning the phone also closes and opens the screen, but the recording goes on.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        if (activity?.isChangingConfigurations != true) recorder.interrupt()
    }
    DisposableEffect(recorder) {
        onDispose { if (activity?.isChangingConfigurations != true) recorder.cancel() }
    }
    return controls.takeIf { context.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE) }
}

/** The hint above the message box, and how to turn on the microphone. */
@Composable
fun VoiceNotices(controls: VoiceControls) {
    val context = LocalContext.current
    controls.hint?.let { hint ->
        LaunchedEffect(hint) {
            delay(2_500)
            controls.hint = null
        }
        Text(
            hint,
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier
                .padding(horizontal = 16.dp, vertical = 4.dp)
                .photoChip()
                .semantics { liveRegion = LiveRegionMode.Polite },
        )
    }
    if (controls.needsPermission) {
        AlertDialog(
            onDismissRequest = { controls.needsPermission = false },
            title = { Text("Microphone Access Needed") },
            text = {
                Text(
                    "To record voice messages, allow Yak Yak to use the microphone. " +
                        "In Settings, tap Permissions, then Microphone.",
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    controls.needsPermission = false
                    openAppSettings(context)
                }) { Text("Open Settings") }
            },
            dismissButton = {
                TextButton(onClick = { controls.needsPermission = false }) { Text("Cancel") }
            },
        )
    }
}

private fun openAppSettings(context: Context) {
    val app = Uri.fromParts("package", context.packageName, null)
    runCatching { context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)) }
}

/** Tap to start; in Live Mode hold to record, lift to send and slide away to cancel. */
@Composable
fun VoiceMicButton(controls: VoiceControls) {
    if (!controls.isLiveMode) {
        IconButton(onClick = { controls.start(held = false) }, modifier = Modifier.composerButtonBacking()) {
            Icon(
                Icons.Filled.Mic,
                contentDescription = "Record voice message",
                tint = MaterialTheme.colorScheme.primary,
            )
        }
        return
    }
    val isHeld = controls.recorder.isHeld
    val scale by animateFloatAsState(if (isHeld) 1.2f else 1f, label = "mic")
    val cancelDistance = with(LocalDensity.current) { SLIDE_TO_CANCEL.toPx() }
    // Towards the start of the row.
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) 1 else -1
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(48.dp)
            .composerButtonBacking()
            .semantics {
                contentDescription = "Record voice message"
                role = Role.Button
                // TalkBack can't hold; there it's a tap, and Send.
                onClick("record") {
                    controls.start(held = false)
                    true
                }
            }
            .pointerInput(controls, cancelDistance, direction) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    controls.start(held = true)
                    var isLifted = false
                    try {
                        while (true) {
                            val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                            if (!change.pressed) {
                                // A touch that the phone takes away ends already consumed.
                                isLifted = !change.isConsumed
                                change.consume()
                                break
                            }
                            change.consume()
                            controls.slide((change.position.x - down.position.x) * direction, cancelDistance)
                        }
                    } finally {
                        if (isLifted) controls.release() else controls.loseTouch()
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
            Icons.Filled.Mic,
            contentDescription = null,
            tint = if (isHeld) MaterialTheme.colorScheme.onError else MaterialTheme.colorScheme.primary,
        )
    }
}

/** In place of the message box while recording: Cancel, the time and the live waveform. */
@Composable
fun VoiceRecordingBar(controls: VoiceControls, modifier: Modifier = Modifier) {
    val recorder = controls.recorder
    val paused = recorder.phase as? VoiceRecorder.Phase.Paused
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .background(composerFill(), RoundedCornerShape(24.dp))
            .padding(start = if (recorder.isHeld) 16.dp else 0.dp, end = if (recorder.canResume) 0.dp else 16.dp),
    ) {
        if (!recorder.isHeld) {
            IconButton(onClick = recorder::cancel) {
                Icon(
                    Icons.Filled.Delete,
                    contentDescription = "Cancel recording",
                    tint = MaterialTheme.colorScheme.error,
                )
            }
        }
        if (paused == null) {
            RecordingDot()
        } else {
            Icon(
                Icons.Filled.Pause,
                contentDescription = "Paused",
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
        }
        Text(
            MediaDuration.label(recorder.elapsedSeconds),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
        )
        when {
            paused != null -> {
                Text(
                    paused.reason,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
                )
                if (recorder.canResume) {
                    IconButton(onClick = recorder::resume) {
                        Icon(
                            Icons.Filled.Mic,
                            contentDescription = "Resume recording",
                            tint = MaterialTheme.colorScheme.error,
                        )
                    }
                }
            }
            recorder.isHeld -> {
                LiveWaveform(recorder.liveLevels, Modifier.width(56.dp))
                SlideHint(controls, Modifier.weight(1f))
            }
            else -> LiveWaveform(recorder.liveLevels, Modifier.weight(1f))
        }
    }
}

@Composable
private fun RecordingDot() {
    val alpha by rememberInfiniteTransition(label = "recording").animateFloat(
        initialValue = 1f,
        targetValue = 0.25f,
        animationSpec = infiniteRepeatable(tween(600), RepeatMode.Reverse),
        label = "recording",
    )
    Box(
        Modifier
            .size(10.dp)
            .graphicsLayer { this.alpha = alpha }
            .background(MaterialTheme.colorScheme.error, CircleShape)
            .semantics { contentDescription = "Recording" },
    )
}

/** Moves along as new levels come in at the end. */
@Composable
private fun LiveWaveform(levels: List<Float>, modifier: Modifier = Modifier) {
    val color = MaterialTheme.colorScheme.error
    Canvas(modifier.height(24.dp)) {
        drawVoiceBars(color, progress = 1f, barWidth = 2.dp, spacing = 1.5.dp) { count ->
            val newest = levels.takeLast(count)
            List(count - newest.size) { 0f } + newest
        }
    }
}

@Composable
private fun SlideHint(controls: VoiceControls, modifier: Modifier = Modifier) {
    val cancelDistance = with(LocalDensity.current) { SLIDE_TO_CANCEL.toPx() }
    val color = MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier.graphicsLayer { alpha = 1f - 0.7f * (controls.slid / cancelDistance).coerceIn(0f, 1f) },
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
