package com.ktw.circumvent.util

import java.text.SimpleDateFormat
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

    fun messageTime(epochMs: Long): String =
        SimpleDateFormat("h:mm a", Locale.getDefault()).format(Date(epochMs))

    private fun isSameDay(left: Calendar, right: Calendar): Boolean =
        left.get(Calendar.YEAR) == right.get(Calendar.YEAR) &&
            left.get(Calendar.DAY_OF_YEAR) == right.get(Calendar.DAY_OF_YEAR)
}
