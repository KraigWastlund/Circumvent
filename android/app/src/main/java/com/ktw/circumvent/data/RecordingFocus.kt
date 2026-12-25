package com.ktw.circumvent.data

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Handler
import android.os.Looper

/** Stops other sound on the phone while recording. A call takes this away, which is how we notice it. */
class RecordingFocus(context: Context, private val onLost: () -> Unit) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private var hasFocus = false

    private val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        .setOnAudioFocusChangeListener({ change ->
            // It may arrive just after we let go.
            if (hasFocus && (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)) {
                onLost()
            }
        }, Handler(Looper.getMainLooper()))
        .build()

    /** False when the phone won't let us record now, for example during a call. */
    fun take(): Boolean {
        if (!hasFocus) hasFocus = audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        return hasFocus
    }

    fun letGo() {
        if (hasFocus) audio.abandonAudioFocusRequest(request)
        hasFocus = false
    }
}
