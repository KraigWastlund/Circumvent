package com.ktw.circumvent.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.util.MediaKind
import com.ktw.circumvent.util.MediaLimits
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File
import java.io.IOException

/** Films for [VideoClipRecorder]. */
interface ClipCamera {
    /** Called later, never from within [open] or a function of [Session]. */
    interface Listener {
        fun onStarted()

        /** How much is recorded. */
        fun onProgress(seconds: Double)

        /** After [Session.stop], at the maximum length, or when it broke off. Nothing comes after it. */
        fun onFinished(isComplete: Boolean)

        /** A call, or another app's sound. */
        fun onInterrupted()
    }

    interface Session {
        /** Completes the file. [Listener.onFinished] follows. */
        fun stop()

        /** Lets go of the camera and deletes the file. The listener hears nothing more. */
        fun discard()
    }

    /** Null when the phone won't let us record now, for example during a call. */
    fun open(file: File, withSound: Boolean, listener: Listener): Session?
}

/**
 * Records one short video at a time for the composer's video button. Unlike a voice message it can't
 * be paused: whatever interrupts it discards it, unless it is [Phase.READY]. Use it on the main thread.
 */
class VideoClipRecorder(
    private val camera: ClipCamera,
    private val files: CameraFiles,
    /** The address that `MediaOutbox.sendClip` takes for a file. */
    private val sourceOf: (File) -> String,
    private val scope: CoroutineScope,
    private val now: () -> Long,
    /** True from the start until the video is sent or cancelled. */
    private val onActiveChange: (Boolean) -> Unit,
) {
    enum class Phase {
        IDLE,
        STARTING,
        RECORDING,

        /** Stopped at the maximum length, and waits to be sent or cancelled. */
        READY,
        FINISHING,
    }

    sealed interface Outcome {
        data class Recorded(val source: String) : Outcome
        data object Failed : Outcome
        data object Interrupted : Outcome
    }

    var phase by mutableStateOf(Phase.IDLE)
        private set
    var elapsedSeconds by mutableStateOf(0.0)
        private set

    /** The finger is on the button, and lifting it sends. */
    var isHeld by mutableStateOf(false)
        private set
    var hasSound by mutableStateOf(true)
        private set

    /** Can still be cancelled. */
    val isActive: Boolean get() = phase != Phase.IDLE && phase != Phase.FINISHING

    /** Really recording now, so not yet while the camera starts. */
    var onStarted: () -> Unit = {}

    /** Whether a video that reached the maximum length goes out right away, instead of being [Phase.READY]. */
    var sendsAtLimit: () -> Boolean = { false }
    var onOutcome: (Outcome) -> Unit = {}

    private var session: ClipCamera.Session? = null
    private var source: String? = null
    private var file: File? = null
    private var watchdog: Job? = null
    private var lastSignAt = 0L

    /** Needs the camera permission, and the microphone's for sound. False when it can't record now. */
    fun start(held: Boolean, withSound: Boolean): Boolean {
        if (phase != Phase.IDLE) return false
        onActiveChange(true)
        val file = try {
            files.create(MediaKind.VIDEO)
        } catch (_: IOException) {
            onActiveChange(false)
            return false
        }
        val source = sourceOf(file)
        // From now on, so that opening another chat doesn't delete it as a leftover.
        files.keepForSending(source, file)
        val session = camera.open(file, withSound, Listener())
        if (session == null) {
            files.release(source)
            onActiveChange(false)
            return false
        }
        this.session = session
        this.source = source
        this.file = file
        isHeld = held
        hasSound = withSound
        phase = Phase.STARTING
        lastSignAt = now()
        watchdog = scope.launch {
            while (true) {
                delay(WATCH_MS)
                if (now() - lastSignAt > STALLED_MS) fail()
            }
        }
        return true
    }

    /** Stops; [onOutcome] gets the video. False when it was too short, and is deleted. */
    fun finish(): Boolean {
        if (!isActive) return true
        if (phase == Phase.READY) {
            deliver()
            return true
        }
        if (elapsedSeconds < MediaLimits.MIN_CLIP_SECONDS) {
            cancel()
            return false
        }
        phase = Phase.FINISHING
        isHeld = false
        lastSignAt = now()
        onActiveChange(false)
        session?.stop()
        return true
    }

    /** Does nothing once the video is on its way. */
    fun cancel() {
        if (isActive) discard()
    }

    /** A finished video stays, but lifting the finger no longer sends it. */
    fun interrupt() {
        if (!isActive) return
        if (phase == Phase.READY) {
            isHeld = false
            return
        }
        discard()
        onOutcome(Outcome.Interrupted)
    }

    private fun deliver() {
        val source = source ?: return
        reset()
        onOutcome(Outcome.Recorded(source))
    }

    private fun fail() {
        discard()
        onOutcome(Outcome.Failed)
    }

    private fun discard() {
        session?.discard()
        source?.let(files::release)
        reset()
    }

    private fun reset() {
        val wasActive = isActive
        watchdog?.cancel()
        session = null
        source = null
        file = null
        elapsedSeconds = 0.0
        isHeld = false
        phase = Phase.IDLE
        if (wasActive) onActiveChange(false)
    }

    private inner class Listener : ClipCamera.Listener {
        override fun onStarted() {
            if (phase != Phase.STARTING) return
            lastSignAt = now()
            phase = Phase.RECORDING
            onStarted()
        }

        override fun onProgress(seconds: Double) {
            lastSignAt = now()
            elapsedSeconds = seconds
        }

        override fun onFinished(isComplete: Boolean) {
            if (source == null) return
            val isUsable = isComplete && (file?.length() ?: 0) > 0
            if (!isUsable) return fail()
            // Send was tapped, or the finger lifted.
            if (phase == Phase.FINISHING || sendsAtLimit()) return deliver()
            watchdog?.cancel()
            phase = Phase.READY
        }

        override fun onInterrupted() = interrupt()
    }

    private companion object {
        const val WATCH_MS = 500L

        /** Starting the camera takes at most a second or two. */
        const val STALLED_MS = 6_000L
    }
}
