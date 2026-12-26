package com.ktw.circumvent.data

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.ktw.circumvent.util.GameSound
import com.ktw.circumvent.util.GameTones
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** Plays the sounds of a live game, unless this person turned them off. */
class GameSounds(private val player: Player, isOn: Boolean, private val save: (Boolean) -> Unit) {
    interface Player {
        fun play(sound: GameSound)

        /** Nothing plays after this. */
        fun release()
    }

    /** The same for every live game, and kept on this phone. */
    var isOn by mutableStateOf(isOn)
        private set

    fun turn(on: Boolean) {
        isOn = on
        save(on)
    }

    fun play(sound: GameSound) {
        if (isOn) player.play(sound)
    }

    fun release() = player.release()

    companion object {
        fun of(context: Context): GameSounds {
            val prefs = context.getSharedPreferences("games", Context.MODE_PRIVATE)
            return GameSounds(TrackPlayer(), prefs.getBoolean(SOUND, true)) { prefs.edit { putBoolean(SOUND, it) } }
        }

        private const val SOUND = "sound"
    }
}

/**
 * Keeps every sound ready in a track of its own, so it plays at once and over the others. It never
 * asks for audio focus, so music goes on. A phone that can't play them has a game without sounds.
 */
private class TrackPlayer : GameSounds.Player {
    private val thread: ExecutorService = Executors.newSingleThreadExecutor { Thread(it, "game-sounds") }

    /** Only on [thread]. */
    private val tracks = mutableMapOf<GameSound, AudioTrack>()

    init {
        GameSound.entries.forEach { sound -> run { track(sound) } }
    }

    override fun play(sound: GameSound) = run {
        val track = track(sound)
        // Also after it has played to its end; only then does it go back to the start.
        track.stop()
        track.reloadStaticData()
        track.play()
    }

    override fun release() {
        run {
            tracks.values.forEach { it.release() }
            tracks.clear()
        }
        thread.shutdown()
    }

    private fun run(work: () -> Unit) {
        if (thread.isShutdown) return
        thread.execute {
            try {
                work()
            } catch (error: RuntimeException) {
                Log.w("GameSounds", "No sound", error)
            }
        }
    }

    private fun track(sound: GameSound): AudioTrack = tracks.getOrPut(sound) {
        val samples = GameTones.render(sound)
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(GameTones.SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build(),
            )
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            .setBufferSizeInBytes(samples.size * Short.SIZE_BYTES)
            .build()
        if (track.write(samples, 0, samples.size) != samples.size) {
            track.release()
            // Not kept, so the next time tries again.
            error("Couldn't fill the track of $sound")
        }
        track
    }
}
