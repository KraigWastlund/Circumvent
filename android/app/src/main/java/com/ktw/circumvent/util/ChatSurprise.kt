package com.ktw.circumvent.util

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * A family prank, and temporary. When someone sends one exact sentence in a chat, that chat shows
 * made-up chat events for three days ("Someone was removed from the conversation."), then says it
 * was a joke. A day later they are gone. The lines are only drawn on the screen: nothing is
 * written, nobody is removed, and nothing is sent.
 *
 * The sentence isn't written here because it contains a family's name and this repo is public.
 * Only its hash is.
 *
 * This is temporary and stays on its own branch: do not merge it into main. Builds made from this
 * branch may only go to testers. Take it out before any public release in the App Store or on
 * Google Play. Nothing in the code checks for that, so it runs in every build.
 *
 * Every phone works out the same lines from the message's ID and time, so the iPhone has the same
 * rules (ChatSurprise.swift). Change both or neither.
 *
 * No views and no clock of its own, so it can be unit tested. Times are whole seconds since 1970.
 */
object ChatSurprise {
    /** A message that started it. */
    data class Start(val messageId: String, val sentAt: Long)

    /** @param people The members it can name: A, B and C. */
    data class Line(val id: String, val time: Long, private val number: Int, private val people: List<String>) {
        val epochMs: Long get() = time * 1_000

        /** @param nameOf The name of a member, or null when it isn't known. */
        fun text(nameOf: (String) -> String?): String {
            val (a, b, c) = people.map { uid -> nameOf(uid)?.takeIf { it.isNotBlank() } ?: "Someone" }
            return text(number, a, b, c)
        }
    }

    const val SENTENCE_HASH: ULong = 0x12c5_0c4f_b296_60bdu

    private const val MINUTE = 60L
    private const val HOUR = 60 * MINUTE
    private const val DAY = 24 * HOUR
    private const val GAP = 10 * MINUTE
    private const val FIRST_WAIT = 30 * MINUTE
    private const val REVEAL_WAIT = 5 * MINUTE
    private val linesPerDay = listOf(3, 5, 8)
    private val mountain = ZoneId.of("America/Denver")

    /**
     * Longer than it can last from the message until the lines are gone: 72 hours, up to 12 more
     * until 8 AM, 5 minutes and 24 hours.
     */
    const val LONGEST = 109 * HOUR

    private fun text(number: Int, a: String, b: String, c: String): String = when (number) {
        0 -> "$a was removed from the conversation."
        1 -> "$a was added to the conversation."
        2 -> "Text Message • RCS"
        3 -> "$b named the conversation \"New Group (2)\"."
        4 -> "$c was removed from the conversation."
        5 -> "$c added $c to the conversation."
        6 -> "Not Encrypted"
        7 -> "Sort Of Encrypted"
        8 -> "$b was added to the conversation. $b is now here twice."
        9 -> "Text Message • Fax"
        10 -> "$a tried to leave the conversation. The conversation said no."
        11 -> "The conversation named $c \"New Group (3)\"."
        12 -> "Encryption has left the conversation."
        13 -> "Someone was added. Nobody knows who."
        14 -> "$a named the conversation \"$a named the conversation\"."
        15 -> "The conversation was removed from the conversation."
        16 -> "Everyone was removed from the conversation."
        else -> "Just kidding! Nobody was removed. This is Yak Yak, not the old group text."
    }

    // The sentence

    /**
     * Capitals, extra spaces and line breaks don't matter. A fixed list of characters, because
     * Swift and Kotlin don't agree on every capital and space.
     */
    fun matches(text: String, sentenceHash: ULong = SENTENCE_HASH): Boolean {
        val plain = StringBuilder()
        var needsSpace = false
        for (char in text) {
            when (char) {
                ' ', '\t', '\n', '\r', '\u00A0' -> needsSpace = plain.isNotEmpty()
                else -> {
                    if (needsSpace) plain.append(' ')
                    needsSpace = false
                    plain.append(if (char in 'A'..'Z') char + 32 else char)
                }
            }
        }
        return StickyNote.stableHash(plain.toString()) == sentenceHash
    }

    /** Whether the message can start it. One that was edited can't, whatever it says now. */
    fun isSentence(message: Message, sentenceHash: ULong = SENTENCE_HASH): Boolean =
        message.type == MessageType.TEXT && !message.isGifOrPoll && message.gif == null &&
            !message.isSending && !message.isDeleted && !message.isEdited &&
            message.text != null && matches(message.text, sentenceHash)

    /**
     * The messages that start it: the first with the sentence, then the first one sent after the
     * lines of that one are gone, and so on.
     * @param messages Oldest first.
     */
    fun starts(messages: List<Message>, sentenceHash: ULong = SENTENCE_HASH): List<Start> {
        val starts = mutableListOf<Start>()
        for (message in messages) {
            if (!isSentence(message, sentenceHash)) continue
            val sentAt = seconds(message.createdAtEpochMs)
            val last = starts.lastOrNull()
            if (last == null || sentAt >= goneAt(last)) starts += Start(message.id, sentAt)
        }
        return starts
    }

    fun seconds(epochMs: Long): Long = Math.floorDiv(epochMs, 1_000L)

    // The lines

    /** Every line of one start, in order. None when fewer than two people are left in the chat. */
    fun lines(start: Start, memberIds: List<String>): List<Line> {
        if (memberIds.size < 2) return emptyList()
        // By hash, so someone who joins or leaves changes as few names as possible.
        val hashes = memberIds.associateWith { StickyNote.stableHash("${start.messageId}/person/$it") }
        val sorted = memberIds.sortedWith(compareBy<String> { hashes[it] }.thenBy { it })
        val people = listOf(sorted[0], sorted[1], sorted.getOrElse(2) { sorted[0] })
        val ending = ending(start)
        val times = linesPerDay.indices.flatMap { times(it, start) } + ending + (ending + REVEAL_WAIT)
        return times.mapIndexed { number, time -> Line("${start.messageId}/line/$number", time, number, people) }
    }

    /** The lines on screen at [now]: those whose time has come, until all of them are gone. */
    fun shownLines(starts: List<Start>, memberIds: List<String>, now: Long): List<Line> {
        val start = starts.lastOrNull { it.sentAt <= now } ?: return emptyList()
        if (now >= goneAt(start)) return emptyList()
        return lines(start, memberIds).filter { it.time <= now }
    }

    fun goneAt(start: Start): Long = ending(start) + REVEAL_WAIT + DAY

    /** 72 hours after the message, or the next 8 AM if that is at night. */
    private fun ending(start: Start): Long {
        val end = start.sentAt + linesPerDay.size * DAY
        return wakingHours(end, end + DAY).first().first
    }

    /**
     * Random times at least [GAP] apart: that much is set aside for each line first, and the
     * lines are spread over the rest.
     */
    private fun times(day: Int, start: Start): List<Long> {
        val count = linesPerDay[day]
        val dayStart = start.sentAt + day * DAY
        val hours = wakingHours(if (day == 0) dayStart + FIRST_WAIT else dayStart, dayStart + DAY - GAP)
        val free = hours.sumOf { (from, to) -> to - from } - (count - 1) * GAP
        return (0 until count)
            .map { (StickyNote.stableHash("${start.messageId}/${day + 1}/$it") % free.toULong()).toLong() }
            .sorted()
            .mapIndexedNotNull { position, offset ->
                var left = offset + position * GAP
                for ((from, to) in hours) {
                    if (left < to - from) return@mapIndexedNotNull from + left
                    left -= to - from
                }
                null
            }
    }

    /** The parts between 8 AM and 9 PM Mountain time, each with its first second and its end. */
    private fun wakingHours(start: Long, end: Long): List<Pair<Long, Long>> {
        val hours = mutableListOf<Pair<Long, Long>>()
        var date = Instant.ofEpochSecond(start).atZone(mountain).toLocalDate()
        while (true) {
            val morning = seconds(date, 8)
            if (morning >= end) return hours
            val from = maxOf(start, morning)
            val to = minOf(end, seconds(date, 21))
            if (from < to) hours += from to to
            date = date.plusDays(1)
        }
    }

    private fun seconds(date: LocalDate, hour: Int): Long = date.atTime(hour, 0).atZone(mountain).toEpochSecond()

    // Their place

    /**
     * The lines to draw under each message, by message ID: under the last loaded one that isn't
     * newer. A line older than every loaded message has no place yet.
     * @param messages The loaded part of the chat, oldest first.
     */
    fun places(lines: List<Line>, messages: List<Message>): Map<String, List<Line>> {
        val places = mutableMapOf<String, MutableList<Line>>()
        for (line in lines) {
            val message = messages.lastOrNull { seconds(it.createdAtEpochMs) <= line.time } ?: continue
            places.getOrPut(message.id) { mutableListOf() } += line
        }
        return places
    }

    /** The messages and the lines under them as rows for [ThreadDays]. */
    fun dayRows(messages: List<Message>, places: Map<String, List<Line>>): List<Pair<String, Long>> =
        messages.flatMap { message ->
            listOf(message.id to message.createdAtEpochMs) + places[message.id].orEmpty().map { it.id to it.epochMs }
        }
}
