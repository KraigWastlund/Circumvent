package com.ktw.circumvent.data

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import com.ktw.circumvent.util.VoicePlaybackRate
import java.io.File
import kotlin.math.min

/**
 * Plays through the speaker, or the earpiece while the phone is held to the ear (the screen is
 * off then). Headphones and Bluetooth speakers are used when connected.
 */
class PhoneVoiceSound(private val context: Context) : VoiceSound {
    override var listener: VoiceSound.Listener? = null
    override val positionSeconds: Double get() = (player?.currentPosition ?: 0L) / 1000.0

    private val audio = context.getSystemService(AudioManager::class.java)
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val proximity: Sensor? = sensors.getDefaultSensor(Sensor.TYPE_PROXIMITY)
    private val handler = Handler(Looper.getMainLooper())

    @Suppress("DEPRECATION")
    private val screenOffAtEar: PowerManager.WakeLock? =
        context.getSystemService(PowerManager::class.java)
            .takeIf { it.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK) }
            ?.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "YakYak:voice")
            ?.apply { setReferenceCounted(false) }

    private var player: ExoPlayer? = null
    private var isWaitingForReady = false
    private var hasFocus = false
    private var isWatchingDevices = false
    private var isWatchingEar = false
    private var isNearEar = false

    override fun load(file: File) {
        val player = player ?: newPlayer().also { player = it }
        isWaitingForReady = true
        player.playWhenReady = false
        player.setMediaItem(MediaItem.fromUri(Uri.fromFile(file)))
        player.prepare()
    }

    override fun play(rate: VoicePlaybackRate): Boolean {
        val player = player ?: return false
        if (!takeFocus()) return false
        if (!isWatchingDevices) {
            isWatchingDevices = true
            audio.registerAudioDeviceCallback(deviceListener, handler)
        }
        updateRoute()
        player.setPlaybackSpeed(rate.speed)
        player.play()
        return true
    }

    override fun pause() {
        player?.pause()
        letGo()
    }

    override fun seek(seconds: Double) {
        player?.seekTo((seconds * 1000).toLong())
    }

    override fun setRate(rate: VoicePlaybackRate) {
        player?.setPlaybackSpeed(rate.speed)
    }

    override fun release() {
        player?.release()
        player = null
        letGo()
    }

    private fun newPlayer() = ExoPlayer.Builder(context)
        .setAudioAttributes(SPEAKER, false)
        .setHandleAudioBecomingNoisy(true)
        .build()
        .apply { addListener(playerListener) }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            when (playbackState) {
                // Also happens after every seek.
                Player.STATE_READY -> if (isWaitingForReady) {
                    isWaitingForReady = false
                    val duration = player?.duration?.takeIf { it != C.TIME_UNSET } ?: 0L
                    listener?.onReady(duration / 1000.0)
                }
                Player.STATE_ENDED -> if (isWaitingForReady) listener?.onFailed() else listener?.onEnded()
                else -> Unit
            }
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY) listener?.onInterrupted()
        }

        override fun onPlayerError(error: PlaybackException) {
            listener?.onFailed()
        }
    }

    // region Other apps' sound

    // ExoPlayer can't do this itself for sound in the earpiece.
    private val focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        // Not as speech, which a short notification sound would pause instead of making quieter.
        .setAudioAttributes(
            android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
                .build(),
        )
        .setOnAudioFocusChangeListener({ change ->
            // It may arrive just after we let go.
            if (hasFocus && (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)) {
                listener?.onInterrupted()
            }
        }, handler)
        .build()

    private fun takeFocus(): Boolean {
        if (!hasFocus) hasFocus = audio.requestAudioFocus(focusRequest) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        return hasFocus
    }

    private fun letGo() {
        if (hasFocus) audio.abandonAudioFocusRequest(focusRequest)
        hasFocus = false
        if (isWatchingDevices) audio.unregisterAudioDeviceCallback(deviceListener)
        isWatchingDevices = false
        watchEar(false)
    }

    // endregion

    // region Speaker or earpiece

    private val deviceListener = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = updateRoute()
        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = updateRoute()
    }

    private val earListener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) {
            // Many sensors only tell near (0) from far (their maximum).
            val isNear = event.values[0] < min(event.sensor.maximumRange, NEAR_CM)
            if (!isWatchingEar || isNear == isNearEar) return
            isNearEar = isNear
            applyRoute()
        }

        override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit
    }

    private fun updateRoute() {
        val outputs = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }
        watchEar(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE in outputs && outputs.none { it in EXTERNAL_OUTPUTS })
        applyRoute()
    }

    private fun applyRoute() {
        val wanted = if (isNearEar) EARPIECE else SPEAKER
        player?.let { if (it.audioAttributes != wanted) it.setAudioAttributes(wanted, false) }
    }

    private fun watchEar(watch: Boolean) {
        if (watch == isWatchingEar) return
        if (watch) {
            if (proximity == null) return
            isWatchingEar = sensors.registerListener(earListener, proximity, SensorManager.SENSOR_DELAY_NORMAL, handler)
            if (isWatchingEar) screenOffAtEar?.acquire(MAX_PLAYING_MS)
        } else {
            isWatchingEar = false
            isNearEar = false
            sensors.unregisterListener(earListener)
            // The screen stays off until the phone leaves the ear.
            screenOffAtEar?.takeIf { it.isHeld }?.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
        }
    }

    // endregion

    private companion object {
        const val NEAR_CM = 5f

        /** Longer than any voice message; it is let go of as soon as the sound stops. */
        const val MAX_PLAYING_MS = 60L * 60 * 1000

        val SPEAKER: AudioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()

        /** The sound of a call, which phones play through the earpiece. */
        val EARPIECE: AudioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_VOICE_COMMUNICATION)
            .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
            .build()

        /** Not Bluetooth SCO: a watch has it too, but voice messages don't play there. */
        val EXTERNAL_OUTPUTS = setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_LINE_ANALOG,
            AudioDeviceInfo.TYPE_LINE_DIGITAL,
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_BLE_SPEAKER,
            AudioDeviceInfo.TYPE_HEARING_AID,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_USB_ACCESSORY,
            AudioDeviceInfo.TYPE_HDMI,
            AudioDeviceInfo.TYPE_DOCK,
        )
    }
}
