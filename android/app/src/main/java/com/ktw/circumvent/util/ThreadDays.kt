package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message
import java.time.Instant
import java.time.ZoneId

object ThreadDays {
    /**
     * Ids of messages that get a date line above them: the first one, and every one from a
     * later day than all messages before it, so the lines never go back in time.
     */
    fun startIds(messages: List<Message>, zone: ZoneId = ZoneId.systemDefault()): Set<String> {
        val starts = mutableSetOf<String>()
        var nextDayMs = Long.MIN_VALUE
        for (message in messages) {
            if (message.createdAtEpochMs < nextDayMs) continue
            starts += message.id
            nextDayMs = Instant.ofEpochMilli(message.createdAtEpochMs).atZone(zone).toLocalDate()
                .plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
        }
        return starts
    }
}
