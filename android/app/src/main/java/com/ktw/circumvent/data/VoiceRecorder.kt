package com.ktw.circumvent.data

import android.content.Context
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.util.VoiceLimits
import com.ktw.circumvent.util.VoiceWaveform
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File
import java.io.IOException

/** Writes the sound for [VoiceRecorder]. */
interface VoiceMic {
    interface Listener {
        /** A call, another app's sound, or the recording broke off. */
        fun onInterrupted()
    }

    var listener: Listener?

    /** False when the phone won't let us record now, for example during a call. */
    fun start(file: File): Boolean
    fun pause()
    fun resume(): Boolean

    /** The loudest sound since the last call, 0 to 32767. */
    fun amplitude(): Int

    /** Completes the file and lets go of the microphone. False when the file can't be used. */
    fun stop(): Boolean
}

/** A finished recording, for [MediaOutbox.sendVoice]. */
data class VoiceRecording(val file: File, val sizeBytes: Long, val durationSeconds: Double, val waveform: String)

/**
 * Records one voice message at a time, like `VoiceRecorder.swift` on the iPhone. A call or leaving
 * the app pauses it, so it can still be sent or cancelled. Use it on the main thread.
 */
class VoiceRecorder(
    private val mic: VoiceMic,
    private val folder: File,
    private val scope: CoroutineScope,
    private val now: () -> Long,
    /** True from the start until the recording is sent or cancelled. */
    private val onActiveChange: (Boolean) -> Unit,
) : VoiceMic.Listener {
    sealed interface Phase {
        data object Idle : Phase
        data object Recording : Phase

        /** Waits to be sent, cancelled or gone on with. */
        data class Paused(val reason: String) : Phase
    }

    sealed interface Result {
        data class Recorded(val recording: VoiceRecording) : Result
        data object TooShort : Result
        data object Failed : Result
    }

    var phase by mutableStateOf<Phase>(Phase.Idle)
        private set
    var elapsedSeconds by mutableStateOf(0.0)
        private set

    /** The newest levels, 0...1, the last one now. */
    var liveLevels by mutableStateOf(emptyList<Float>())
        private set

    /** The finger is on the microphone, and lifting it sends. */
    var isHeld by mutableStateOf(false)
        private set

    val isActive: Boolean get() = phase != Phase.Idle
    val canResume: Boolean get() = phase is Phase.Paused && elapsedSeconds < VoiceLimits.MAX_SECONDS

    private var file: File? = null
    private val levels = mutableListOf<Float>()
    private var meterJob: Job? = null
    private var resumedAt = 0L
    private var secondsBefore = 0.0

    init {
        mic.listener = this
    }

    /** Needs the microphone permission. False when it can't record now. */
    fun start(held: Boolean): Boolean {
        if (isActive) return false
        onActiveChange(true)
        val file = try {
            folder.mkdirs()
            File.createTempFile("voice", ".m4a", folder)
        } catch (_: IOException) {
            null
        }
        if (file == null || !mic.start(file)) {
            file?.delete()
            onActiveChange(false)
            return false
        }
        this.file = file
        isHeld = held
        run()
        return true
    }

    /** Pauses, and no longer sends when the finger is lifted. */
    fun interrupt() {
        isHeld = false
        pause("Recording paused")
    }

    fun resume() {
        if (canResume && mic.resume()) run()
    }

    fun cancel() {
        if (!isActive) return
        mic.stop()
        file?.delete()
        reset()
    }

    /** Stops. What can't be sent is deleted. */
    fun finish(): Result {
        val file = file ?: return Result.TooShort
        updateElapsed()
        val seconds = elapsedSeconds
        val isComplete = mic.stop()
        val waveform = VoiceWaveform.encode(VoiceWaveform.downsample(levels, VoiceLimits.WAVEFORM_BARS))
        reset()
        val size = file.length()
        if (seconds >= VoiceLimits.MIN_SECONDS && isComplete && size > 0) {
            return Result.Recorded(VoiceRecording(file, size, seconds, waveform))
        }
        file.delete()
        return if (seconds < VoiceLimits.MIN_SECONDS) Result.TooShort else Result.Failed
    }

    override fun onInterrupted() = interrupt()

    private fun run() {
        phase = Phase.Recording
        resumedAt = now()
        secondsBefore = elapsedSeconds
        meterJob = scope.launch {
            while (true) {
                delay(METER_MS)
                val level = VoiceWaveform.level(mic.amplitude())
                levels += level
                liveLevels = (liveLevels + level).takeLast(LIVE_BARS)
                updateElapsed()
                if (elapsedSeconds >= VoiceLimits.MAX_SECONDS) pause("Maximum length reached")
            }
        }
    }

    private fun pause(reason: String) {
        if (phase != Phase.Recording) return
        updateElapsed()
        mic.pause()
        phase = Phase.Paused(reason)
        meterJob?.cancel()
    }

    private fun updateElapsed() {
        if (phase == Phase.Recording) elapsedSeconds = secondsBefore + (now() - resumedAt) / 1000.0
    }

    private fun reset() {
        meterJob?.cancel()
        file = null
        levels.clear()
        liveLevels = emptyList()
        elapsedSeconds = 0.0
        isHeld = false
        phase = Phase.Idle
        onActiveChange(false)
    }

    companion object {
        private const val METER_MS = 50L
        private const val LIVE_BARS = 80

        private fun folder(context: Context) = File(context.cacheDir, "voice-recordings")

        fun of(context: Context, scope: CoroutineScope) = VoiceRecorder(
            PhoneVoiceMic(context),
            folder(context),
            scope,
            now = SystemClock::elapsedRealtime,
            onActiveChange = { VoicePlayer.shared.isRecording = it },
        )

        /** Left by recordings and sends that were going on when the app was closed. */
        fun deleteLeftovers(context: Context) {
            folder(context).deleteRecursively()
        }
    }
}
