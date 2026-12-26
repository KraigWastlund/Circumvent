package com.ktw.circumvent.util

/** What this device has told the others about its typing in one chat, so nothing is written twice. */
class TypingPulse {
    private var publishedAtEpochMs: Long? = null

    /** The user typed. True when that has to be published now. */
    fun typed(nowEpochMs: Long = System.currentTimeMillis()): Boolean {
        if (!TypingPresence.shouldPublish(publishedAtEpochMs, nowEpochMs)) return false
        publishedAtEpochMs = nowEpochMs
        return true
    }

    /** The user sent, emptied the box or left. True when something was published that has to go. */
    fun stopped(): Boolean {
        val wasPublished = publishedAtEpochMs != null
        publishedAtEpochMs = null
        return wasPublished
    }
}
