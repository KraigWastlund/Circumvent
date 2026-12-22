package com.ktw.circumvent.util

object TypingPresence {
    const val EXPIRY_MS = 6_000L
    const val THROTTLE_MS = 2_500L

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
