package com.ktw.circumvent.data

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * Puts the phone's sound in call mode, which is what turns on its echo cancellation, and on the
 * loudspeaker unless there is a headset. On the main thread.
 */
class CallAudio(context: Context, private val onEvent: (VoiceEvent) -> Unit) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var isActive = false
    private var modeBefore = AudioManager.MODE_NORMAL

    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(ATTRIBUTES)
        .setOnAudioFocusChangeListener({ change ->
            // It may arrive just after we let go.
            if (isActive) {
                when (change) {
                    AudioManager.AUDIOFOCUS_GAIN -> {
                        // A phone call leaves its own mode behind.
                        takeOver()
                        onEvent(VoiceEvent.Interrupted(false))
                    }
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> onEvent(VoiceEvent.Interrupted(true))
                    AudioManager.AUDIOFOCUS_LOSS -> onEvent(VoiceEvent.Stopped("Voice chat stopped because another app is using the sound."))
                }
            }
        }, main)
        .build()

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>?) = route()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>?) = route()
    }

    /** False when something more important has the sound, such as a call. */
    fun start(): Boolean {
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        isActive = true
        modeBefore = audio.mode
        takeOver()
        audio.registerAudioDeviceCallback(devices, main)
        return true
    }

    fun stop() {
        if (!isActive) return
        isActive = false
        audio.unregisterAudioDeviceCallback(devices)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            audio.clearCommunicationDevice()
        } else {
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = false
        }
        audio.mode = modeBefore
        audio.abandonAudioFocusRequest(focus)
    }

    private fun takeOver() {
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        route()
    }

    private fun route() {
        if (!isActive) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val best = audio.availableCommunicationDevices
                .filter { it.type in PREFERRED }
                .minByOrNull { PREFERRED.indexOf(it.type) } ?: return
            if (audio.communicationDevice?.id != best.id) audio.setCommunicationDevice(best)
        } else {
            val hasHeadset = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in WIRED }
            @Suppress("DEPRECATION")
            audio.isSpeakerphoneOn = !hasHeadset
        }
    }

    companion object {
        val ATTRIBUTES: AudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()

        private val WIRED = listOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_USB_HEADSET,
        )

        /** Best first. The earpiece isn't here: nobody holds a game to their ear. */
        private val PREFERRED = WIRED +
            listOf(AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
    }
}
