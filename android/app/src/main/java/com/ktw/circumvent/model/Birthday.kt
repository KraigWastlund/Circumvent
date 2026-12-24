package com.ktw.circumvent.model

import com.ktw.circumvent.util.BirthdayDates
import java.time.Instant
import java.time.MonthDay
import java.time.ZoneId

/**
 * This person's own birthday, from their profile. The iPhone app's FamilyEvent reads and writes
 * the same documents, so keep the fields and the reminder rule in step with it and with
 * functions/src/events.ts, which sends the reminders.
 */
data class Birthday(
    /** Null until it's saved for the first time. */
    val id: String? = null,
    /** Without a year: nobody has to share their age. */
    val date: MonthDay,
    val reminder: Reminder = Reminder.DAY,
    /** The chats whose members see it and get the reminder too. Empty keeps it private. */
    val sharedWith: Set<String> = emptySet(),
    /** The zone reminders go by. Kept when the birthday is changed somewhere else. */
    val timeZone: ZoneId = ZoneId.systemDefault(),
) {
    enum class Reminder(val field: String, val daysBefore: Long, val label: String) {
        SAME_DAY("sameDay", 0, "That day at 9 AM"),
        DAY("day", 1, "1 day before at 9 AM"),
        WEEK("week", 7, "1 week before at 9 AM"),
    }

    /** The first reminder after [now]. */
    fun nextReminder(now: Instant): Instant {
        val thisYear = now.atZone(timeZone).year
        // A reminder a week before January 3 is in the year before, so look two years on.
        return (thisYear..thisYear + 2)
            // February 29 becomes February 28 in other years.
            .map { date.atYear(it).minusDays(reminder.daysBefore).atTime(REMINDER_HOUR, 0).atZone(timeZone).toInstant() }
            .first { it > now }
    }

    /** What the app writes, without the timestamps. */
    fun fields(name: String): Map<String, Any> = mapOf(
        "kind" to KIND,
        "title" to title(name),
        "date" to BirthdayDates.field(date),
        "timeZone" to timeZone.id,
        "reminder" to reminder.field,
        "sharedWith" to sharedWith.sorted(),
    )

    companion object {
        const val KIND = "birthday"

        /** Same limit as in the Firestore rules. */
        const val MAX_SHARED_CHATS = 100
        private const val MAX_TITLE_LENGTH = 80
        private const val REMINDER_HOUR = 9

        /** A birthday goes by the person's name. */
        fun title(name: String): String {
            val short = name.trim().take(MAX_TITLE_LENGTH)
            return if (short.lastOrNull()?.isHighSurrogate() == true) short.dropLast(1) else short
        }

        /** Null for anything but this person's own birthday, such as one they added for someone else. */
        fun from(id: String, data: Map<String, *>): Birthday? {
            val sharedWith = data["sharedWith"] as? List<*> ?: return null
            if (data["kind"] != KIND) return null
            return Birthday(
                id = id,
                date = (data["date"] as? String)?.let(BirthdayDates::parse) ?: return null,
                reminder = Reminder.entries.firstOrNull { it.field == data["reminder"] } ?: Reminder.DAY,
                sharedWith = sharedWith.filterIsInstance<String>().toSet(),
                timeZone = runCatching { ZoneId.of(data["timeZone"] as String) }.getOrElse { ZoneId.systemDefault() },
            )
        }
    }
}
