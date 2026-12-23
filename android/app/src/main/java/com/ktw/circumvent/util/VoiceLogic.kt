package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message

/** A voice message's bars: stored as one hex digit (0-f) per bar, drawn as heights 0...1. */
object VoiceWaveform {
    private const val MAX_BARS = 128

    /** Empty for a missing or malformed string; the bubble then draws flat bars. */
    fun decode(stored: String?): List<Float> {
        if (stored.isNullOrEmpty() || stored.length > MAX_BARS) return emptyList()
        return stored.map { char ->
            val value = when (char) {
                in '0'..'9' -> char - '0'
                in 'a'..'f' -> char - 'a' + 10
                in 'A'..'F' -> char - 'A' + 10
                else -> return emptyList()
            }
            value / 15f
        }
    }

    /** Fits [levels] to exactly [count] bars. */
    fun resample(levels: List<Float>, count: Int): List<Float> {
        if (count <= 0) return emptyList()
        if (levels.isEmpty()) return List(count) { 0f }
        return List(count) { index -> levels[(index.toLong() * levels.size / count).toInt()] }
    }
}

enum class VoicePlaybackRate(val speed: Float, val label: String) {
    NORMAL(1f, "1x"),
    FAST(1.5f, "1.5x"),
    FASTEST(2f, "2x"),
    ;

    val next: VoicePlaybackRate get() = entries[(ordinal + 1) % entries.size]

    companion object {
        fun of(speed: Float): VoicePlaybackRate = entries.firstOrNull { it.speed == speed } ?: NORMAL
    }
}

/** Which voice messages are new to the user, and which one plays next. */
object VoiceQueue {
    /** Never true for the user's own. */
    fun isUnplayed(message: Message, currentUid: String, playedIds: Set<String>): Boolean =
        message.isVoice && message.senderId != currentUid && message.id !in playedIds

    /** The first unplayed voice message below [finishedId] in the chat. */
    fun nextUnplayed(
        finishedId: String,
        messages: List<Message>,
        currentUid: String,
        playedIds: Set<String>,
    ): Message? {
        val index = messages.indexOfFirst { it.id == finishedId }
        if (index < 0) return null
        return messages.drop(index + 1).firstOrNull { isUnplayed(it, currentUid, playedIds) }
    }
}
