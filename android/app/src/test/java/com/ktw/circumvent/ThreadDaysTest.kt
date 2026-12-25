package com.ktw.circumvent

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.RelativeTimestamp
import com.ktw.circumvent.util.ThreadDays
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ThreadDaysTest {
    private val zone = ZoneId.of("America/Denver")

    private fun at(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0): Long =
        LocalDateTime.of(year, month, day, hour, minute).atZone(zone).toInstant().toEpochMilli()

    private fun title(epochMs: Long, now: Long) = RelativeTimestamp.dayTitle(epochMs, now, zone, Locale.US)

    private fun starts(vararg rows: Pair<String, Long>) =
        ThreadDays.startIds(rows.map { (id, ms) -> message(id, ms) }, zone)

    @Test
    fun titles() {
        val now = at(2026, 12, 23, 9)
        assertEquals("Today", title(at(2026, 12, 23, 0), now))
        assertEquals("Yesterday", title(at(2026, 12, 22, 23, 59), now))
        assertEquals("Mon, Dec 21", title(at(2026, 12, 21, 3, 25), now))
        assertEquals("Sun, Dec 21, 2025", title(at(2025, 12, 21, 12), now))
    }

    @Test
    fun todayTurnsIntoYesterdayAtMidnight() {
        val sent = at(2026, 12, 31, 23, 58)
        assertEquals("Today", title(sent, at(2026, 12, 31, 23, 59)))
        assertEquals("Yesterday", title(sent, at(2027, 1, 1, 0)))
    }

    @Test
    fun firstMessageOfEachDayStartsIt() {
        assertEquals(
            setOf("a", "c", "d"),
            starts(
                "a" to at(2026, 12, 21, 3, 25),
                "b" to at(2026, 12, 21, 23, 59),
                "c" to at(2026, 12, 22, 0),
                "d" to at(2026, 12, 23, 2, 45),
                "e" to at(2026, 12, 23, 2, 55),
            ),
        )
        assertTrue(starts().isEmpty())
    }

    @Test
    fun linesNeverGoBackInTime() {
        assertEquals(
            setOf("today"),
            starts(
                "today" to at(2026, 12, 23, 8),
                "older" to at(2026, 12, 22, 20),
                "newer" to at(2026, 12, 23, 9),
            ),
        )
    }

    @Test
    fun daysThatAreNot24HoursLong() {
        // Clocks go back on Nov 1, 2026, so that day has 25 hours.
        assertEquals(
            setOf("a", "c"),
            starts(
                "a" to at(2026, 11, 1, 0),
                "b" to at(2026, 11, 1, 23, 30),
                "c" to at(2026, 11, 2, 0),
            ),
        )
    }

    @Test
    fun rowsThatAreNotMessages() {
        assertEquals(
            setOf("a", "line"),
            ThreadDays.startIdsOfRows(
                listOf("a" to at(2026, 12, 21, 9), "line" to at(2026, 12, 22, 9), "b" to at(2026, 12, 22, 10)), zone,
            ),
        )
    }

    private fun message(id: String, createdAtEpochMs: Long) = Message(
        id = id,
        chatId = "chat",
        senderId = "alice",
        type = MessageType.TEXT,
        text = "Hello",
        createdAtEpochMs = createdAtEpochMs,
    )
}
