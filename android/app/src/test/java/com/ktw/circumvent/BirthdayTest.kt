package com.ktw.circumvent

import com.ktw.circumvent.model.Birthday
import com.ktw.circumvent.model.Birthday.Reminder
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.ui.shareableChats
import com.ktw.circumvent.util.BirthdayDates
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.MonthDay
import java.time.ZoneId
import java.util.TimeZone

class BirthdayTest {
    private val denver = ZoneId.of("America/Denver")
    private val today = LocalDate.of(2026, 12, 23)

    private fun millis(date: String) = Instant.parse("${date}T00:00:00Z").toEpochMilli()

    @Test
    fun keepsOnlyTheMonthAndDayOfThePickedDate() {
        val before = TimeZone.getDefault()
        try {
            // The picker's dates are in UTC: neither side of it may move the day.
            for (zone in listOf("America/Denver", "Pacific/Kiritimati", "UTC")) {
                TimeZone.setDefault(TimeZone.getTimeZone(zone))
                assertEquals(MonthDay.of(6, 10), BirthdayDates.fromPicker(millis("1984-06-10")))
                assertEquals(MonthDay.of(1, 1), BirthdayDates.fromPicker(millis("2026-01-01")))
                assertEquals(MonthDay.of(2, 29), BirthdayDates.fromPicker(millis("2024-02-29")))
            }
        } finally {
            TimeZone.setDefault(before)
        }
    }

    @Test
    fun opensThePickerOnTheSavedDay() {
        assertEquals(millis("2026-06-10"), BirthdayDates.toPicker(MonthDay.of(6, 10), today))
        assertEquals(millis("2024-02-29"), BirthdayDates.toPicker(MonthDay.of(2, 29), today))
    }

    @Test
    fun storesDatesLikeTheIPhone() {
        assertEquals("06-01", BirthdayDates.field(MonthDay.of(6, 1)))
        assertEquals(MonthDay.of(2, 29), BirthdayDates.parse("02-29"))
        for (bad in listOf("02-30", "13-01", "6-1", "2026-06-01", "")) assertNull(bad, BirthdayDates.parse(bad))
    }

    /** The same cases as FamilyEventTests.swift and functions/test/events.test.ts. */
    @Test
    fun remindsAtNineInTheMorning() {
        fun next(date: MonthDay, reminder: Reminder, now: String) =
            Birthday(date = date, reminder = reminder, timeZone = denver).nextReminder(Instant.parse(now)).toString()

        val june = MonthDay.of(6, 10)
        assertEquals("2026-06-09T15:00:00Z", next(june, Reminder.DAY, "2026-06-09T14:59:59Z"))
        assertEquals("2027-06-09T15:00:00Z", next(june, Reminder.DAY, "2026-06-09T15:00:00Z"))
        // The reminder is in the year before the birthday.
        assertEquals("2026-12-27T16:00:00Z", next(MonthDay.of(1, 3), Reminder.WEEK, "2026-12-23T00:00:00Z"))
        assertEquals("2027-12-27T16:00:00Z", next(MonthDay.of(1, 3), Reminder.WEEK, "2026-12-28T00:00:00Z"))
        val leapDay = MonthDay.of(2, 29)
        assertEquals("2027-02-28T16:00:00Z", next(leapDay, Reminder.SAME_DAY, "2026-12-23T00:00:00Z"))
        assertEquals("2028-02-29T16:00:00Z", next(leapDay, Reminder.SAME_DAY, "2027-12-23T00:00:00Z"))
    }

    @Test
    fun readsBackWhatItWrites() {
        val birthday = Birthday("b", MonthDay.of(6, 10), Reminder.WEEK, setOf("z", "a"), denver)
        val fields = birthday.fields(" Kraig ")
        assertEquals(
            mapOf(
                "kind" to "birthday", "title" to "Kraig", "date" to "06-10", "timeZone" to "America/Denver",
                "reminder" to "week", "sharedWith" to listOf("a", "z"),
            ),
            fields,
        )
        assertEquals(birthday, Birthday.from("b", fields))
        // Someone else's birthday that this person added, and an event.
        assertNull(Birthday.from("b", fields - "sharedWith"))
        assertNull(Birthday.from("b", fields + ("kind" to "event") + ("date" to "2027-06-10")))
    }

    @Test
    fun offersChatsWhereItCanBeShared() {
        fun chat(id: String, other: String, isGroup: Boolean = false) =
            Chat(id, listOf("me", other), isGroup, createdBy = "me", createdAtEpochMs = 1, updatedAtEpochMs = 1)
        val session = SessionState(
            uid = "me",
            chats = listOf(chat("friend", "ann"), chat("blocked", "bob"), chat("group", "bob", isGroup = true)),
            blockedUids = listOf("bob"),
        )
        assertEquals(listOf("friend", "group"), shareableChats(session, null).map { it.id })
        val shared = Birthday(date = MonthDay.of(6, 10), sharedWith = setOf("blocked"))
        assertEquals(listOf("friend", "blocked", "group"), shareableChats(session, shared).map { it.id })
    }
}
