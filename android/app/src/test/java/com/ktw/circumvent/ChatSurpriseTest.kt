package com.ktw.circumvent

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.ChatSurprise
import com.ktw.circumvent.util.ThreadDays
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Checks the rules against the examples the iPhone's tests read too (ChatSurpriseTests.swift). */
class ChatSurpriseTest {
    private val examples = JSONObject(File("../../firebase/tests/chatSurprise.json").readText())
    private val sentence = examples.getString("sentence")
    private val hash = examples.getString("sentenceHash").toULong()
    private val zone = ZoneId.of("America/Denver")
    private val names = mapOf("ann" to "Ann", "ben" to "Ben", "cat" to "Cat", "dan" to "Dan")

    private fun JSONArray.strings(): List<String> = List(length(), ::getString)

    private fun JSONArray.objects(): List<JSONObject> = List(length(), ::getJSONObject)

    private fun at(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0): Long =
        LocalDateTime.of(year, month, day, hour, minute).atZone(zone).toEpochSecond()

    private fun message(id: String, sentAt: Long, text: String? = sentence) = Message(
        id = id, chatId = "c", senderId = "ann", type = MessageType.TEXT, text = text, createdAtEpochMs = sentAt * 1_000,
    )

    // Examples

    @Test
    fun sentence() {
        for (text in examples.getJSONArray("matching").strings()) assertTrue(text, ChatSurprise.matches(text, hash))
        for (text in examples.getJSONArray("notMatching").strings()) assertFalse(text, ChatSurprise.matches(text, hash))
        assertFalse("The app looks for another sentence", ChatSurprise.matches(sentence))
    }

    @Test
    fun linesNamesAndTimes() {
        for (example in examples.getJSONArray("schedules").objects()) {
            val about = example.getString("about")
            val id = example.getString("id")
            val sentAtMs = example.getLong("sentAtMs")
            val names = example.getJSONObject("names")
            val memberIds = example.getJSONArray("memberIds").strings()
            val expected = example.getJSONArray("lines").objects()
                .map { it.getLong("at") to it.getString("text") }

            val starts = ChatSurprise.starts(listOf(message(id, 0).copy(createdAtEpochMs = sentAtMs)), hash)
            assertEquals(about, listOf(ChatSurprise.Start(id, sentAtMs / 1_000)), starts)
            for (members in listOf(memberIds, memberIds.reversed())) {
                val lines = ChatSurprise.lines(starts[0], members)
                assertEquals(about, expected, lines.map { line -> line.time to line.text { names.opt(it) as String? } })
            }
            assertEquals(about, example.getLong("goneAt"), ChatSurprise.goneAt(starts[0]))
        }
    }

    @Test
    fun messagesThatStartIt() {
        for (example in examples.getJSONArray("histories").objects()) {
            val messages = example.getJSONArray("messages").objects().map {
                Message(
                    id = it.getString("id"),
                    chatId = "c",
                    senderId = "ann",
                    type = if (it.optBoolean("event")) MessageType.MEMBER_ADDED else MessageType.TEXT,
                    text = it.opt("text") as? String,
                    isGifOrPoll = it.optBoolean("gif") || it.optBoolean("poll"),
                    isEdited = it.optBoolean("edited"),
                    createdAtEpochMs = it.getLong("sentAtMs"),
                    isSending = it.optBoolean("sending"),
                    isDeleted = it.optBoolean("deleted"),
                )
            }
            assertEquals(
                example.getString("about"),
                example.getJSONArray("starts").strings(),
                ChatSurprise.starts(messages, hash).map { it.messageId },
            )
        }
    }

    // Times

    /** Also a week around every change of the clocks in 2026 and 2027. */
    @Test
    fun timesKeepTheRules() {
        var longest = 0L
        val weeks = listOf(
            LocalDate.of(2026, 3, 3), LocalDate.of(2026, 10, 27), LocalDate.of(2027, 3, 9), LocalDate.of(2027, 11, 2),
            LocalDate.of(2026, 12, 28),
        )
        for (week in weeks) {
            val first = week.atStartOfDay(zone).toEpochSecond()
            for (minute in 0L until 8 * 24 * 60 step 7) {
                val start = ChatSurprise.Start("m$minute", first + minute * 60 + minute % 60)
                val times = ChatSurprise.lines(start, listOf("ann", "ben")).map { it.time }
                assertEquals(18, times.size)
                assertEquals(
                    listOf(0L, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2),
                    times.take(16).map { (it - start.sentAt) / 86_400 },
                )
                assertTrue(times[0] >= start.sentAt + 30 * 60)
                for (time in times.take(17)) {
                    assertTrue("$start", Instant.ofEpochSecond(time).atZone(zone).hour in 8 until 21)
                }
                assertTrue("$start", times.take(17).zipWithNext().all { (a, b) -> b - a >= 600 })
                assertTrue(times[16] >= start.sentAt + 72 * 3_600)
                assertEquals(times[16] + 300, times[17])
                assertEquals(times[17] + 24 * 3_600, ChatSurprise.goneAt(start))
                longest = maxOf(longest, ChatSurprise.goneAt(start) - start.sentAt)
            }
        }
        assertTrue(longest < ChatSurprise.LONGEST)
        assertTrue(longest > 107 * 3_600)
    }

    @Test
    fun endingWaitsForTheMorning() {
        fun endings(sentAt: Long) =
            ChatSurprise.lines(ChatSurprise.Start("m", sentAt), listOf("ann", "ben")).takeLast(2).map { it.time }
        assertEquals(listOf(at(2027, 1, 16, 8), at(2027, 1, 16, 8, 5)), endings(at(2027, 1, 12, 21)))
        assertEquals(listOf(at(2027, 1, 15, 8), at(2027, 1, 15, 8, 5)), endings(at(2027, 1, 12, 7, 59)))
        assertEquals(listOf(at(2027, 1, 15, 8), at(2027, 1, 15, 8, 5)), endings(at(2027, 1, 12, 8)))
        assertEquals(listOf(at(2027, 1, 15, 20, 58), at(2027, 1, 15, 21, 3)), endings(at(2027, 1, 12, 20, 58)))
    }

    // People

    @Test
    fun someoneWhoJoinsChangesNoNameUnlessTheySortFirst() {
        val start = ChatSurprise.Start("m", at(2027, 1, 12, 14))
        fun texts(memberIds: Collection<String>) = ChatSurprise.lines(start, memberIds.toList()).map { it.text(names::get) }
        val before = texts(names.keys)
        // Whoever isn't named sorts after the three who are.
        val unnamed = names.keys.filter { uid -> before.none { names.getValue(uid) in it } }
        assertEquals(1, unnamed.size)
        assertEquals(before, texts(names.keys - unnamed.toSet()))
    }

    // What shows when

    @Test
    fun linesShowWhenTheirTimeComesUntilAllAreGone() {
        val first = ChatSurprise.Start("a", at(2027, 1, 12, 14))
        val second = ChatSurprise.Start("b", ChatSurprise.goneAt(first))
        val members = listOf("ann", "ben")
        fun shown(now: Long) = ChatSurprise.shownLines(listOf(first, second), members, now).map { it.id }
        val times = ChatSurprise.lines(first, members).map { it.time }
        assertEquals(emptyList<String>(), shown(first.sentAt - 1))
        assertEquals(emptyList<String>(), shown(times[0] - 1))
        assertEquals(listOf("a/line/0"), shown(times[0]))
        assertEquals(18, shown(times[17]).size)
        assertEquals(18, shown(second.sentAt - 1).size)
        assertEquals(emptyList<String>(), shown(second.sentAt))
        assertEquals("b/line/0", shown(second.sentAt + 2 * 86_400).first())
    }

    // Places

    private val firstLines =
        ChatSurprise.lines(ChatSurprise.Start("m", at(2027, 1, 12, 9)), listOf("ann", "ben")).take(4)

    @Test
    fun linesGoUnderTheLastMessageThatIsNotNewer() {
        val times = firstLines.map { it.time }
        fun places(vararg messages: Message) =
            ChatSurprise.places(firstLines, messages.toList()).mapValues { (_, lines) -> lines.map { it.time } }
        assertEquals(emptyMap<String, List<Long>>(), places())
        assertEquals(emptyMap<String, List<Long>>(), places(message("late", times[3] + 1)))
        // The first is older than every loaded message.
        assertEquals(
            mapOf("a" to listOf(times[1]), "b" to listOf(times[2]), "c" to listOf(times[3])),
            places(message("a", times[0] + 1), message("b", times[2] - 1), message("c", times[3])),
        )
        // In the same second, also when the message came later in it.
        val sameSecond = message("same", 0).copy(createdAtEpochMs = times[1] * 1_000 + 900)
        assertEquals(
            mapOf("a" to listOf(times[0]), "same" to times.drop(1)),
            places(message("a", times[0] - 5), sameSecond),
        )
    }

    @Test
    fun theFirstThingOfADayGetsTheDateLine() {
        // The fourth comes a day after the message.
        val line = firstLines.last()
        val morning = Instant.ofEpochSecond(line.time).atZone(zone).toLocalDate().atStartOfDay(zone).toEpochSecond()
        val messages = listOf(message("before", morning - 60), message("after", line.time + 60))
        val places = ChatSurprise.places(listOf(line), messages)
        assertEquals(setOf("before", line.id), ThreadDays.startIdsOfRows(ChatSurprise.dayRows(messages, places), zone))
        assertEquals(setOf("before", "after"), ThreadDays.startIdsOfRows(ChatSurprise.dayRows(messages, emptyMap()), zone))
    }
}
