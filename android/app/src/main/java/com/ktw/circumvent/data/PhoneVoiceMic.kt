package com.ktw.circumvent.data

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.ktw.circumvent.util.VoiceLimits
import java.io.File

/** Records AAC in an MPEG-4 file, like the iPhone app. Other sound on the phone stops meanwhile. */
class PhoneVoiceMic(private val context: Context) : VoiceMic {
    override var listener: VoiceMic.Listener? = null

    private val audio = context.getSystemService(AudioManager::class.java)
    private var recorder: MediaRecorder? = null
    private var hasFocus = false

    // A call takes this away, which is how we notice it.
    private val focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        .setOnAudioFocusChangeListener({ change ->
            // It may arrive just after we let go.
            if (hasFocus && (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)) {
                listener?.onInterrupted()
            }
        }, Handler(Looper.getMainLooper()))
        .build()

    // The caller has asked for the permission.
    @SuppressLint("MissingPermission")
    override fun start(file: File): Boolean {
        if (!takeFocus()) return false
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
            letGo()
            return false
        }
        this.recorder = recorder
        return true
    }

    override fun pause() {
        runCatching { recorder?.pause() }
        letGo()
    }

    override fun resume(): Boolean {
        val recorder = recorder ?: return false
        if (!takeFocus()) return false
        val isResumed = runCatching { recorder.resume() }.isSuccess
        if (!isResumed) letGo()
        return isResumed
    }

    override fun amplitude(): Int = runCatching { recorder?.maxAmplitude }.getOrNull() ?: 0

    override fun stop(): Boolean {
        // It throws when nothing usable was recorded.
        val isComplete = runCatching { checkNotNull(recorder).stop() }.isSuccess
        recorder?.release()
        recorder = null
        letGo()
        return isComplete
    }

    @Suppress("DEPRECATION")
    private fun newRecorder() =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(context) else MediaRecorder()

    private fun takeFocus(): Boolean {
        if (!hasFocus) hasFocus = audio.requestAudioFocus(focusRequest) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        return hasFocus
    }

    private fun letGo() {
        if (hasFocus) audio.abandonAudioFocusRequest(focusRequest)
        hasFocus = false
    }
}
