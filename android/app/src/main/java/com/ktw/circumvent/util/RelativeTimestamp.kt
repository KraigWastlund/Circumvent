package com.ktw.circumvent.util

import java.text.SimpleDateFormat
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.time.temporal.WeekFields
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit

object RelativeTimestamp {
    fun string(epochMs: Long, nowMs: Long = System.currentTimeMillis()): String {
        val seconds = TimeUnit.MILLISECONDS.toSeconds(nowMs - epochMs)
        if (seconds < 45) return "Just now"
        if (seconds < 3600) return "${maxOf(1, seconds / 60)}m"

        val now = Calendar.getInstance().apply { timeInMillis = nowMs }
        val then = Calendar.getInstance().apply { timeInMillis = epochMs }
        if (isSameDay(now, then)) {
            return SimpleDateFormat("h:mm a", Locale.getDefault()).format(Date(epochMs))
        }
        val yesterday = Calendar.getInstance().apply {
            timeInMillis = nowMs
            add(Calendar.DAY_OF_YEAR, -1)
        }
        if (isSameDay(yesterday, then)) return "Yesterday"
        if (seconds < 60 * 60 * 24 * 6) {
            return SimpleDateFormat("EEE", Locale.getDefault()).format(Date(epochMs))
        }
        return SimpleDateFormat("MMM d", Locale.getDefault()).format(Date(epochMs))
    }

    /** Shown next to a message when the chat is pulled aside. The date lines tell which day it is. */
    fun messageTime(epochMs: Long): String =
        SimpleDateFormat("h:mm a", Locale.getDefault()).format(Date(epochMs))

    /**
     * A message's time with its day, for TalkBack and deleted messages: "3:07 AM" today, then
     * "Yesterday 11:48 PM", "Monday 11:48 PM" (up to three days ago, or earlier this week), and
     * "Dec 18 11:48 PM", with the year when it isn't this year.
     */
    fun messageStamp(
        epochMs: Long,
        nowMs: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault(),
        locale: Locale = Locale.getDefault(),
    ): String {
        val at = Instant.ofEpochMilli(epochMs).atZone(zone)
        val day = at.toLocalDate()
        val today = Instant.ofEpochMilli(nowMs).atZone(zone).toLocalDate()
        val time = at.format(DateTimeFormatter.ofPattern("h:mm a", locale))
        val daysAgo = ChronoUnit.DAYS.between(day, today)
        // A message can be slightly ahead of this phone's clock.
        if (daysAgo <= 0) return time
        if (daysAgo == 1L) return "Yesterday $time"
        val firstDayOfWeek = WeekFields.of(locale).dayOfWeek()
        val pattern = when {
            daysAgo <= 3 || day.with(firstDayOfWeek, 1) == today.with(firstDayOfWeek, 1) -> "EEEE"
            day.year == today.year -> "MMM d"
            else -> "MMM d, yyyy"
        }
        return "${day.format(DateTimeFormatter.ofPattern(pattern, locale))} $time"
    }

    /**
     * The date line between days in a chat: "Today", "Yesterday", "Mon, Dec 21", and with the
     * year when it isn't this year.
     */
    fun dayTitle(
        epochMs: Long,
        nowMs: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault(),
        locale: Locale = Locale.getDefault(),
    ): String {
        val day = Instant.ofEpochMilli(epochMs).atZone(zone).toLocalDate()
        val today = Instant.ofEpochMilli(nowMs).atZone(zone).toLocalDate()
        if (day == today) return "Today"
        if (day == today.minusDays(1)) return "Yesterday"
        val pattern = if (day.year == today.year) "EEE, MMM d" else "EEE, MMM d, yyyy"
        return day.format(DateTimeFormatter.ofPattern(pattern, locale))
    }

    private fun isSameDay(left: Calendar, right: Calendar): Boolean =
        left.get(Calendar.YEAR) == right.get(Calendar.YEAR) &&
            left.get(Calendar.DAY_OF_YEAR) == right.get(Calendar.DAY_OF_YEAR)
}
