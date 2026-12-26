package com.ktw.circumvent.data

import android.content.Context
import android.content.pm.PackageManager
import androidx.core.content.edit
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.model.VoiceSignal

/** The microphone, the speaker and the connections of this phone. */
interface VoicePhone {
    /**
     * Gets the sound ready. [onEvent] may be called on any thread. Throws a [VoiceException] when
     * the phone won't let us have the sound now, for example during a call.
     */
    fun open(onEvent: (VoiceEvent) -> Unit): VoiceCall
}

sealed interface VoiceEvent {
    /** A phone call or the like began, and will end. */
    data class Interrupted(val isInterrupted: Boolean) : VoiceEvent

    /** There is no going on. */
    data class Stopped(val problem: String) : VoiceEvent
}

/** From open to close. Both switches begin off. */
interface VoiceCall {
    /** Sends silence while off. The connections stay, so it is on again at once. */
    fun setMicrophone(isOn: Boolean)

    /** Plays the others. */
    fun setSpeaker(isOn: Boolean)

    /** To one other person. [onEvent] may be called on any thread. */
    fun link(onEvent: (LinkEvent) -> Unit): VoiceLink

    /** Lets go of everything, also the links. */
    fun close()
}

sealed interface LinkEvent {
    data class Found(val candidate: VoiceSignal.Candidate) : LinkEvent

    data object Connected : LinkEvent

    data object Failed : LinkEvent
}

/** How loud it is, from 0 to 1. */
data class VoiceLevels(val own: Double = 0.0, val other: Double = 0.0)

/** Those that wait throw a [VoiceException] when it didn't work. */
interface VoiceLink {
    /** @param isRestart Looks for a new way to reach the other phone. */
    suspend fun offer(isRestart: Boolean): VoiceSignal.Description

    suspend fun answer(): VoiceSignal.Description

    /** From here on it looks for candidates. */
    suspend fun setOwn(description: VoiceSignal.Description)

    suspend fun setOther(description: VoiceSignal.Description)

    /** Only after [setOther]. */
    fun add(candidate: VoiceSignal.Candidate)

    suspend fun levels(): VoiceLevels

    fun close()
}

/** What this phone remembers about voice chat in games. */
interface GameVoiceSettings {
    /** This person turned it on, so it is on in the next game too. */
    var isOn: Boolean
    var isMuted: Boolean
}

class SavedGameVoiceSettings(context: Context) : GameVoiceSettings {
    private val prefs = context.getSharedPreferences("games", Context.MODE_PRIVATE)

    override var isOn: Boolean
        get() = prefs.getBoolean("voice", false)
        set(value) = prefs.edit { putBoolean("voice", value) }

    override var isMuted: Boolean
        get() = prefs.getBoolean("voiceMuted", false)
        set(value) = prefs.edit { putBoolean("voiceMuted", value) }
}

/** Everything a voice chat needs from outside. */
class VoiceTools(
    val source: VoiceSource,
    val phone: VoicePhone,
    val settings: GameVoiceSettings,
    val hasMicrophone: Boolean = true,
) {
    companion object {
        val shared by lazy {
            val context = FirebaseApp.getInstance().applicationContext
            VoiceTools(
                VoiceChatRepository(),
                WebRtcVoicePhone(context),
                SavedGameVoiceSettings(context),
                context.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE),
            )
        }
    }
}
