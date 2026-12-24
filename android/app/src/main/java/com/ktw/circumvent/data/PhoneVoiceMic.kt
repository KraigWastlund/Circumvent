package com.ktw.circumvent.data

import android.annotation.SuppressLint
import android.content.Context
import android.media.MediaRecorder
import android.os.Build
import com.ktw.circumvent.util.VoiceLimits
import java.io.File

/** Records AAC in an MPEG-4 file, like the iPhone app. Other sound on the phone stops meanwhile. */
class PhoneVoiceMic(private val context: Context) : VoiceMic {
    override var listener: VoiceMic.Listener? = null

    private var recorder: MediaRecorder? = null
    private val focus = RecordingFocus(context) { listener?.onInterrupted() }

    // The caller has asked for the permission.
    @SuppressLint("MissingPermission")
    override fun start(file: File): Boolean {
        if (!focus.take()) return false
        val recorder = newRecorder()
        try {
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            recorder.setAudioChannels(1)
            recorder.setAudioSamplingRate(VoiceLimits.SAMPLE_RATE)
            recorder.setAudioEncodingBitRate(VoiceLimits.BIT_RATE)
            recorder.setOutputFile(file.path)
            recorder.setOnErrorListener { _, _, _ -> listener?.onInterrupted() }
            recorder.prepare()
            recorder.start()
        } catch (_: Exception) {
            // Another app may be using the microphone.
            recorder.release()
            focus.letGo()
            return false
        }
        this.recorder = recorder
        return true
    }

    override fun pause() {
        runCatching { recorder?.pause() }
        focus.letGo()
    }

    override fun resume(): Boolean {
        val recorder = recorder ?: return false
        if (!focus.take()) return false
        val isResumed = runCatching { recorder.resume() }.isSuccess
        if (!isResumed) focus.letGo()
        return isResumed
    }

    override fun amplitude(): Int = runCatching { recorder?.maxAmplitude }.getOrNull() ?: 0

    override fun stop(): Boolean {
        // It throws when nothing usable was recorded.
        val isComplete = runCatching { checkNotNull(recorder).stop() }.isSuccess
        recorder?.release()
        recorder = null
        focus.letGo()
        return isComplete
    }

    @Suppress("DEPRECATION")
    private fun newRecorder() =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(context) else MediaRecorder()
}
