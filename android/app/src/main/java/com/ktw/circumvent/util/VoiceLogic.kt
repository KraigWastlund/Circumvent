package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.roundToInt

/** The same as `VoiceLimits` on the iPhone. The rules allow files under 10 MB. */
object VoiceLimits {
    const val MAX_BYTES = 10L * 1024 * 1024

    /** About 2.4 MB. */
    const val MAX_SECONDS = 600.0

    /** Shorter ones are accidental taps. */
    const val MIN_SECONDS = 0.5

    /** Bars stored with each message. */
    const val WAVEFORM_BARS = 48
    const val SAMPLE_RATE = 22_050
    const val BIT_RATE = 32_000
}

/** A voice message's bars: stored as one hex digit (0-f) per bar, drawn as heights 0...1. */
object VoiceWaveform {
    private const val MAX_BARS = 128
    private const val QUIETEST_DB = -50f

    /** Android tells how loud the peak was, the iPhone the average, which is about this much lower. */
    private const val PEAK_OVER_AVERAGE_DB = 10f

    /** Bar height for a peak of 0 to 32767. */
    fun level(amplitude: Int): Float {
        if (amplitude <= 0) return 0f
        val db = 20 * log10(amplitude / 32767f) - PEAK_OVER_AVERAGE_DB
        return ((db - QUIETEST_DB) / -QUIETEST_DB).coerceIn(0f, 1f)
    }

    /** At most [bars] bars, each the loudest of its part of [levels]. */
    fun downsample(levels: List<Float>, bars: Int): List<Float> {
        if (levels.size <= bars) return levels.toList()
        return List(bars) { bar ->
            val start = (bar.toLong() * levels.size / bars).toInt()
            val end = max(start + 1, ((bar + 1L) * levels.size / bars).toInt())
            levels.subList(start, end).max()
        }
    }

    fun encode(levels: List<Float>): String =
        levels.take(MAX_BARS).joinToString("") { (it.coerceIn(0f, 1f) * 15).roundToInt().toString(16) }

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

    /**
     * The first unplayed voice message that is in [new] but not in [old] and was sent after
     * [sinceEpochMs], so that older ones don't start to play when the chat loads.
     */
    fun newArrival(
        old: List<Message>,
        new: List<Message>,
        sinceEpochMs: Long,
        currentUid: String,
        playedIds: Set<String>,
    ): Message? {
        val known = old.mapTo(HashSet()) { it.id }
        return new.firstOrNull {
            it.id !in known &&
                it.createdAtEpochMs >= sinceEpochMs - CLOCK_SLACK_MS &&
                isUnplayed(it, currentUid, playedIds)
        }
    }

    /** The phone's clock may be ahead of the server's. */
    private const val CLOCK_SLACK_MS = 10_000L
}
