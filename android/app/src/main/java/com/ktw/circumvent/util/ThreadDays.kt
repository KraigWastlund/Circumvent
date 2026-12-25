package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message
import java.time.Instant
import java.time.ZoneId

object ThreadDays {
    /**
     * Ids of messages that get a date line above them: the first one, and every one from a
     * later day than all messages before it, so the lines never go back in time.
     */
    fun startIds(messages: List<Message>, zone: ZoneId = ZoneId.systemDefault()): Set<String> =
        startIdsOfRows(messages.map { it.id to it.createdAtEpochMs }, zone)

    /** The same for rows with an id and a time in milliseconds. */
    fun startIdsOfRows(rows: List<Pair<String, Long>>, zone: ZoneId = ZoneId.systemDefault()): Set<String> {
        val starts = mutableSetOf<String>()
        var nextDayMs = Long.MIN_VALUE
        for ((id, epochMs) in rows) {
            if (epochMs < nextDayMs) continue
            starts += id
            nextDayMs = Instant.ofEpochMilli(epochMs).atZone(zone).toLocalDate()
                .plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
        }
        return starts
    }
}
