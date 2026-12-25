package com.ktw.circumvent

import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.ui.MessageTextSizes
import com.ktw.circumvent.ui.stickyNoteWidth
import com.ktw.circumvent.util.BigEmoji
import com.ktw.circumvent.util.FormattedText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same cases as testBigEmojiCount on the iPhone, and a few more. */
class BigEmojiTest {
    private fun count(text: String, runs: String = "", lines: String = ""): Int? {
        val wire = """{"v":1,"h":"${FormattedText.fingerprint(text)}","r":[$runs],"p":[$lines]}"""
        return BigEmoji.count(FormattedText.of(text, wire))
    }

    @Test
    fun countsOneToThreeEmoji() {
        mapOf(
            "😀" to 1, "😀😂" to 2, "🎉 🎂 🎁" to 3, "❤️" to 1, "👍🏽" to 1, "☝🏽" to 1, "✌️🏽" to 1,
            "👨‍👩‍👧‍👦🏳️‍🌈🇺🇸" to 3, "1️⃣" to 1, "#️⃣*️⃣" to 2, "❤️‍🔥👁️‍🗨️🧑🏽‍⚕️" to 3, "🇺🇸🇨🇦🇲🇽" to 3,
            "👍🏽👍🏿👍🏻" to 3, "🏴󠁧󠁢󠁳󠁣󠁴󠁿🏴‍☠️" to 2, "🫠🫶🏽" to 2, "👩🏽‍❤️‍💋‍👨🏿" to 1, " 😀 " to 1,
        ).forEach { (text, expected) -> assertEquals(text, expected, count(text)) }
    }

    @Test
    fun otherTextIsNotBig() {
        listOf(
            "", " ", "😀😀😀😀", "👍🏽👍🏽👍🏽👍🏽", "🇺🇸🇨🇦🇲🇽🇯🇵", "Hi 😀", "😀!", "123", "1", "#", "©", "™", "❤",
            "\u2764\uFE0E", "😀\uFE0E", "😀\n😀", ":)", "日本", "é",
        ).forEach { assertNull(it, count(it)) }
    }

    @Test
    fun formattingThatShowsOnEmojiKeepsThemSmall() {
        fun styled(field: String) = count("😀", runs = """{"s":0,"n":2,$field}""")
        listOf(""""b":true""", """"i":true""", """"z":"large"""", """"c":"#D02020"""").forEach {
            assertEquals(it, 1, styled(it))
        }
        listOf(""""z":"small"""", """"h":"yellow"""", """"u":true""", """"x":true""").forEach {
            assertNull(it, styled(it))
        }
        assertNull(count("😀", lines = """{"s":0,"n":1,"l":"bullet"}"""))
        assertNull(count("😀", lines = """{"s":0,"n":1,"a":"center"}"""))
    }

    @Test
    fun fewerEmojiAreBigger() = MessageTextSizes.entries.forEach { sizes ->
        val (one, two, three) = (1..BigEmoji.MAX_COUNT).map { sizes.bigEmoji(it).value }
        assertTrue(one > two && two >= three && three > sizes.large.value)
    }

    @Test
    fun stickyNotesHaveRoomForThree() {
        fun width(text: String) = stickyNoteWidth(
            Message(id = "m", chatId = "c", senderId = "a", type = MessageType.TEXT, text = text, createdAtEpochMs = 0),
            fontScale = 1f,
        )
        assertEquals(170f, width("😀"))
        assertEquals(230f, width("😀 😀 😀"))
        assertEquals(170f, width("😀😀😀😀"))
    }
}
