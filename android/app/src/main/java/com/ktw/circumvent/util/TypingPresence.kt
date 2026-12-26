package com.ktw.circumvent.util

object TypingPresence {
    /** Longer than [THROTTLE_MS], so a late pulse or a clock that is a little off doesn't make it flicker. */
    const val EXPIRY_MS = 8_500L
    const val THROTTLE_MS = 5_000L

    /** The latest time per person, from the typing documents and from older app versions. */
    fun combined(typingAtEpochMs: Map<String, Long>, olderVersions: Map<String, Long>): Map<String, Long> =
        (typingAtEpochMs.keys + olderVersions.keys).associateWith { uid ->
            maxOf(typingAtEpochMs[uid] ?: Long.MIN_VALUE, olderVersions[uid] ?: Long.MIN_VALUE)
        }

    fun activeTypistIds(
        typingAtEpochMs: Map<String, Long>,
        currentUid: String,
        nowEpochMs: Long = System.currentTimeMillis(),
    ): List<String> =
        typingAtEpochMs
            .filter { (uid, at) -> uid != currentUid && nowEpochMs - at <= EXPIRY_MS }
            .keys
            .sorted()

    fun indicatorText(names: List<String>): String? {
        val cleaned = names.map { it.trim() }.filter { it.isNotEmpty() }
        return when (cleaned.size) {
            0 -> null
            1 -> "${cleaned[0]} is typing…"
            else -> "${cleaned.size} people are typing…"
        }
    }

    fun shouldPublish(lastPublishedAtEpochMs: Long?, nowEpochMs: Long = System.currentTimeMillis()): Boolean {
        if (lastPublishedAtEpochMs == null) return true
        return nowEpochMs - lastPublishedAtEpochMs >= THROTTLE_MS
    }
}
