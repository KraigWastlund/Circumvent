package com.ktw.circumvent.util

import java.time.Instant
import java.time.LocalDate
import java.time.MonthDay
import java.time.ZoneOffset
import java.util.Locale

/** A birthday's month and day, as stored ("02-29") and in the date picker, which has whole dates. */
object BirthdayDates {
    const val FIRST_YEAR = 1900

    fun field(date: MonthDay): String = String.format(Locale.ROOT, "%02d-%02d", date.monthValue, date.dayOfMonth)

    fun parse(field: String): MonthDay? = runCatching { MonthDay.parse("--$field") }.getOrNull()

    /** The picker counts in UTC, whatever zone the phone is in. */
    fun fromPicker(utcMillis: Long): MonthDay =
        MonthDay.from(Instant.ofEpochMilli(utcMillis).atOffset(ZoneOffset.UTC))

    /** Where the picker opens: this year, or for February 29 the latest year that has one. */
    fun toPicker(date: MonthDay, today: LocalDate): Long {
        val year = (today.year downTo FIRST_YEAR).first(date::isValidYear)
        return date.atYear(year).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    }
}
