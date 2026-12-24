package com.ktw.circumvent.ui

import android.Manifest
import android.content.Context
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.SystemClock
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.Preview
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.ktw.circumvent.data.CameraFiles
import com.ktw.circumvent.data.PhoneClipCamera
import com.ktw.circumvent.data.SavedVoiceSettings
import com.ktw.circumvent.data.VideoClipRecorder
import com.ktw.circumvent.data.VideoClipRecorder.Phase
import com.ktw.circumvent.data.VoicePlayer
import com.ktw.circumvent.util.MediaDuration
import com.ktw.circumvent.util.MediaLimits

private const val HOLD_HINT = "Hold the video button to record, release to send."

/** Sliding further than this part of the way to Cancel looks like cancelling. */
private const val CANCEL_INTENT = 0.2f

/** What the video button, its preview and Send do in the open chat. Follows Live Mode, like [VoiceControls]. */
@Stable
class VideoClipControls(val recorder: VideoClipRecorder, val isLiveMode: Boolean) : HoldToRecord {
    /** A tap shouldn't make the camera flash up. */
    override val holdDelayMs: Long get() = 150

    override var hint by mutableStateOf<String?>(null)
    override var holdHint = HOLD_HINT
    override val isHeld: Boolean get() = recorder.isHeld
    var needsPermission by mutableStateOf(false)
    override var slid by mutableFloatStateOf(0f)
        private set

    /** Without the microphone, videos have no sound. */
    internal var hasMicrophone: () -> Boolean = { false }

    /** The camera is allowed, and the microphone was at least asked for. */
    internal var hasAsked: () -> Boolean = { false }
    internal var askPermissions: () -> Unit = {}
    internal var showPreviewOn: (Preview.SurfaceProvider?) -> Unit = {}
    internal var vibrate: () -> Unit = {}

    /** Gets a source for `MediaOutbox.sendClip`. */
    internal var onRecorded: (String) -> Unit = {}
    internal var onError: (String) -> Unit = {}
    private var wasAskedByHolding = true
    private var isCancelling = false

    init {
        recorder.onStarted = { vibrate() }
        // Otherwise it waits for Send, or for the finger that is on its way to Cancel.
        recorder.sendsAtLimit = { recorder.isHeld && !isCancelling }
        recorder.onOutcome = { outcome ->
            when (outcome) {
                is VideoClipRecorder.Outcome.Recorded -> {
                    vibrate()
                    onRecorded(outcome.source)
                }
                VideoClipRecorder.Outcome.Interrupted -> hint = "Recording stopped. Nothing was sent."
                VideoClipRecorder.Outcome.Failed ->
                    onError("Couldn't record a video. A call or another app may be using the camera.")
            }
        }
    }

    /** Too short for a hold, in Live Mode. */
    override fun tap() {
        if (recorder.phase != Phase.IDLE) return
        if (hasAsked()) hint = holdHint else ask(held = true)
    }

    override fun start(held: Boolean) {
        // The last one may still be finishing.
        if (recorder.phase != Phase.IDLE) return
        hint = null
        slid = 0f
        isCancelling = false
        when {
            !hasAsked() -> ask(held)
            !recorder.start(held, withSound = hasMicrophone()) ->
                onError("Couldn't start recording. A call or another app may be using the camera or microphone.")
        }
    }

    private fun ask(held: Boolean) {
        wasAskedByHolding = held
        askPermissions()
    }

    internal fun onPermissionAnswer(hasCamera: Boolean) = when {
        !hasCamera -> needsPermission = true
        // The question ended the hold.
        wasAskedByHolding -> hint = if (hasMicrophone()) holdHint else "Videos will have no sound. $holdHint"
        else -> start(held = false)
    }

    override fun slide(distance: Float, cancelDistance: Float) {
        if (!recorder.isHeld) return
        slid = distance.coerceAtLeast(0f)
        isCancelling = slid > cancelDistance * CANCEL_INTENT
        if (slid < cancelDistance) {
            // Back from Cancel, after the maximum length.
            if (recorder.phase == Phase.READY && !isCancelling) send()
            return
        }
        recorder.cancel()
        vibrate()
        hint = "Recording cancelled"
    }

    /** Does nothing if the video was cancelled, or already sent at the maximum length. */
    override fun release() {
        if (recorder.isHeld) send()
    }

    override fun loseTouch() {
        if (recorder.isHeld) recorder.interrupt()
    }

    fun send() {
        val wasHeld = recorder.isHeld
        if (!recorder.finish()) hint = if (wasHeld) holdHint else "Too short to send."
    }
}

/**
 * Discards the recording when the app leaves the screen or the chat closes. Null without a front
 * camera. [chat] is anything that is different for another chat.
 */
@Composable
fun rememberVideoClipControls(
    chat: Any,
    onRecorded: (String) -> Unit,
    onError: (String) -> Unit,
): VideoClipControls? {
    val context = LocalContext.current
    if (!remember(context) { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_FRONT) }) return null
    val screen = LocalLifecycleOwner.current
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val controls = remember(context, screen, chat) {
        val camera = PhoneClipCamera(context.applicationContext, screen)
        val recorder = VideoClipRecorder(
            camera,
            CameraFiles.shared(context),
            sourceOf = { shareableUri(context, it).toString() },
            scope,
            now = SystemClock::elapsedRealtime,
            onActiveChange = { VoicePlayer.shared.isRecording = it },
        )
        VideoClipControls(recorder, SavedVoiceSettings(context).isLiveMode).apply {
            showPreviewOn = { camera.previewSurface = it }
        }
    }
    val asked = remember(context) { context.getSharedPreferences("video-clips", Context.MODE_PRIVATE) }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        asked.edit { putBoolean(ASKED_FOR_SOUND, true) }
        controls.onPermissionAnswer(context.isAllowed(Manifest.permission.CAMERA))
    }
    controls.hasMicrophone = { context.isAllowed(Manifest.permission.RECORD_AUDIO) }
    controls.hasAsked = {
        context.isAllowed(Manifest.permission.CAMERA) &&
            (controls.hasMicrophone() || asked.getBoolean(ASKED_FOR_SOUND, false))
    }
    controls.askPermissions = {
        permissions.launch(arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO))
    }
    controls.vibrate = { haptics.performHapticFeedback(HapticFeedbackType.LongPress) }
    controls.onRecorded = onRecorded
    controls.onError = onError

    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { controls.recorder.interrupt() }
    DisposableEffect(controls) {
        onDispose { controls.recorder.cancel() }
    }
    return controls
}

private const val ASKED_FOR_SOUND = "askedForSound"

/** Tap to start; in Live Mode hold to record, lift to send and slide away to cancel. */
@Composable
fun VideoClipButton(controls: VideoClipControls) =
    RecordButton(controls, controls.isLiveMode, Icons.Filled.Videocam, "Record video message")

/**
 * Above the message box: the hint, how to turn on the camera, and what is being recorded.
 * [availableHeight] is the height in pixels that this shares with the messages and the message box.
 * [previewAtStart] keeps the preview away from a finger above the buttons, as with [RecordPicker].
 */
@Composable
fun VideoClipPanel(controls: VideoClipControls, availableHeight: Int, previewAtStart: Boolean = false) {
    RecordingHint(controls.hint, onShown = { controls.hint = null })
    if (controls.needsPermission) CameraAccessDialog(onClose = { controls.needsPermission = false })
    val phase = controls.recorder.phase
    if (phase == Phase.IDLE) return
    KeepOrientation()
    // Also while the video is being finished: it still gets its last pictures.
    if (phase != Phase.READY) ClipPreview(controls, availableHeight, previewAtStart)
}

@Composable
private fun ClipPreview(controls: VideoClipControls, availableHeight: Int, atStart: Boolean) {
    val recorder = controls.recorder
    val isUpright = LocalConfiguration.current.orientation != Configuration.ORIENTATION_LANDSCAPE
    // Leaves some of the messages in view when the keyboard is up.
    val height = with(LocalDensity.current) { (availableHeight * 0.55f).toDp() }.coerceIn(96.dp, 280.dp)
    // Another screen came over the chat. At the maximum length this only closes, maybe under a held finger.
    DisposableEffect(controls) {
        onDispose { if (recorder.phase != Phase.READY) recorder.interrupt() }
    }
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
        contentAlignment = if (atStart) Alignment.CenterStart else Alignment.CenterEnd,
    ) {
        Box(
            Modifier
                .height(height)
                .aspectRatio(if (isUpright) 9f / 16 else 16f / 9, matchHeightConstraintsFirst = true)
                .clip(RoundedCornerShape(18.dp))
                .background(Color.Black),
        ) {
            AndroidView(
                factory = { context ->
                    PreviewView(context).apply {
                        // Can be clipped to round corners, unlike the default.
                        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                        controls.showPreviewOn(surfaceProvider)
                    }
                },
                onRelease = { controls.showPreviewOn(null) },
                modifier = Modifier.fillMaxSize().clearAndSetSemantics {},
            )
            if (recorder.phase != Phase.RECORDING) {
                CircularProgressIndicator(Modifier.align(Alignment.Center).size(28.dp), color = Color.White)
            }
            if (!recorder.hasSound) {
                Icon(
                    Icons.Filled.MicOff,
                    contentDescription = "No sound",
                    tint = Color.White,
                    modifier = Modifier.align(Alignment.TopStart).padding(8.dp).overVideo().padding(4.dp).size(16.dp),
                )
            }
            if (recorder.phase == Phase.RECORDING) {
                Text(
                    "${MediaDuration.label(recorder.elapsedSeconds)} / " +
                        MediaDuration.label(MediaLimits.MAX_CLIP_SECONDS.toDouble()),
                    style = MaterialTheme.typography.labelMedium,
                    color = Color.White,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(8.dp)
                        .overVideo()
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
        }
    }
}

private fun Modifier.overVideo() = background(Color.Black.copy(alpha = 0.45f), CircleShape)

/** Turning the phone would start the screen over, and discard the video. */
@Composable
private fun KeepOrientation() {
    val activity = LocalActivity.current ?: return
    DisposableEffect(activity) {
        val before = activity.requestedOrientation
        activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LOCKED
        onDispose { activity.requestedOrientation = before }
    }
}

/** In place of the message box while recording, and until the video is sent: how to cancel. */
@Composable
fun VideoClipBar(controls: VideoClipControls, modifier: Modifier = Modifier) {
    val recorder = controls.recorder
    val isReady = recorder.phase == Phase.READY
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .background(composerFill(), RoundedCornerShape(24.dp))
            .padding(start = if (recorder.isHeld) 16.dp else 0.dp, end = 16.dp),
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
        if (isReady) {
            Icon(
                Icons.Filled.Pause,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
        } else if (recorder.phase == Phase.RECORDING) {
            RecordingDot()
        }
        // The time is on the preview: next to a held button there is only room for the hint.
        if (recorder.isHeld) {
            SlideHint(controls, Modifier.weight(1f))
        } else {
            Text(
                when {
                    isReady -> "Maximum length reached"
                    recorder.phase == Phase.STARTING -> "Starting…"
                    else -> "Recording video"
                },
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
    }
}
