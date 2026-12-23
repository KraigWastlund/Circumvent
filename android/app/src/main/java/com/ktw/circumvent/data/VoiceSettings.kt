package com.ktw.circumvent.data

import android.content.Context
import androidx.core.content.edit
import com.ktw.circumvent.util.VoicePlaybackRate

/** What this device remembers about voice messages. */
interface VoiceSettings {
    var rate: VoicePlaybackRate

    /** Hold to record, and play new voice messages in the open chat. Off: tap to start, tap to send. */
    var isLiveMode: Boolean

    /** The voice messages [uid] has played here, oldest first. */
    fun playedIds(uid: String): List<String>

    fun savePlayedIds(uid: String, ids: List<String>)
}

class SavedVoiceSettings(context: Context) : VoiceSettings {
    private val prefs = context.getSharedPreferences("voice", Context.MODE_PRIVATE)

    override var rate: VoicePlaybackRate
        get() = VoicePlaybackRate.of(prefs.getFloat("rate", 1f))
        set(value) = prefs.edit { putFloat("rate", value.speed) }

    override var isLiveMode: Boolean
        get() = prefs.getBoolean("liveMode", false)
        set(value) = prefs.edit { putBoolean("liveMode", value) }

    override fun playedIds(uid: String): List<String> =
        prefs.getString("played.$uid", null).orEmpty().split('\n').filter { it.isNotEmpty() }

    override fun savePlayedIds(uid: String, ids: List<String>) =
        prefs.edit { putString("played.$uid", ids.joinToString("\n")) }
}
