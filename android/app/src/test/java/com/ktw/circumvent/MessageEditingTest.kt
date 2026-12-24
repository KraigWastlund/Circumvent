package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.FormatChange
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.MessageEditing
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageEditingTest {
    private fun text(id: String, from: String = "alice", at: Long = 1_000L, text: String = "Hi") =
        Message(id, "c1", from, MessageType.TEXT, text, createdAtEpochMs = at)

    private fun chat(lastMessageAt: Long?) = Chat(
        id = "c1",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 3L,
        lastMessageAtEpochMs = lastMessageAt,
    )

    private fun wire(text: String, runs: String = "", lines: String = "") =
        """{"v":1,"h":"${FormattedText.fingerprint(text)}","r":[$runs],"p":[$lines]}"""

    private fun runs(formatted: FormattedText, field: String = "r"): List<Map<String, Any>> {
        val array = JSONObject(formatted.toWire() ?: return emptyList()).getJSONArray(field)
        return (0 until array.length()).map { index ->
            val run = array.getJSONObject(index)
            run.keys().asSequence().associateWith { run.get(it) }
        }
    }

    /** The words that are bold. */
    private fun bold(formatted: FormattedText): List<String> = runs(formatted).filter { it["b"] == true }.map {
        val start = it["s"] as Int
        formatted.text.substring(start, start + it["n"] as Int)
    }

    @Test
    fun onlyOwnTextMessagesCanBeEdited() {
        val message = text("m1")
        assertTrue(MessageEditing.canEdit(message, "alice"))
        assertFalse(MessageEditing.canEdit(message, "bob"))
        assertFalse(MessageEditing.canEdit(message, null))
        assertFalse(MessageEditing.canEdit(text("m1", from = ""), ""))
        assertFalse(MessageEditing.canEdit(message.copy(type = MessageType.IMAGE), "alice"))
        assertFalse(MessageEditing.canEdit(message.copy(isDeleted = true, text = null), "alice"))
        assertFalse(MessageEditing.canEdit(message.copy(isGifOrPoll = true), "alice"))
    }

    @Test
    fun whatCanBeSaved() {
        val message = text("m1", text = "Hello")
        fun canSave(words: String) = MessageEditing.canSave(FormattedText.plain(words), message)
        assertTrue(canSave("Hello!"))
        assertFalse(canSave(" Hello\n"))
        assertFalse(canSave("  "))
        assertTrue(canSave("a".repeat(4000) + "\n"))
        assertFalse(canSave("a".repeat(4001)))
    }

    @Test
    fun changingOnlyTheFormattingCanBeSaved() {
        val bold = wire("Hello", """{"s":0,"n":5,"b":true}""")
        val message = text("m1", text = "Hello").copy(formatting = bold)
        val start = MessageEditing.startingText(message)
        assertEquals(listOf("Hello"), bold(start))
        assertFalse(MessageEditing.isChanged(start, message))
        val italic = start.changingCharacters(0, 5, FormatChange.italic(true))
        assertTrue(MessageEditing.canSave(italic, message))
        assertFalse(MessageEditing.canSave(italic.changingCharacters(0, 5, FormatChange.italic(false)), message))
        assertTrue(MessageEditing.canSave(FormattedText.plain("Hello"), message))
    }

    @Test
    fun tooLongOrTooMuchFormattingIsExplained() {
        assertNull(MessageEditing.limitText(FormattedText.plain("a".repeat(4000))))
        assertEquals("Messages can be up to 4,000 characters.", MessageEditing.limitText(FormattedText.plain("a".repeat(4001))))
        var checkered = FormattedText.plain("a".repeat(2000))
        for (index in 0 until 2000 step 2) checkered = checkered.changingCharacters(index, index + 1, FormatChange.bold(true))
        assertEquals("This message has too much formatting. Remove some of it.", MessageEditing.limitText(checkered))
        assertNull(checkered.toWire())
    }

    @Test
    fun previewChangesOnlyForTheLatestMessage() {
        val older = text("m1", at = 1_000L)
        val latest = text("m2", at = 2_000L)
        val added = text("m3", from = "system", at = 3_000L)
        val messages = listOf(older, latest, added)
        fun preview(message: Message, lastAt: Long? = 2_000L, new: String = "New") =
            MessageEditing.chatPreviewAfterEditing(message, new, messages, chat(lastAt))
        assertEquals("New", preview(latest))
        assertNull(preview(older))
        // A newer voice message, which this app doesn't show yet.
        assertNull(preview(latest, lastAt = 2_500L))
        assertEquals(280, preview(latest, new = "a".repeat(300))?.length)
    }

    @Test
    fun mapperReadsWhatEditingNeeds() {
        val data = mapOf("senderId" to "alice", "type" to "text", "text" to "Hi", "createdAt" to 1L)
        val plain = FirestoreMapper.message("m1", "c1", data)!!
        assertFalse(plain.isEdited)
        assertFalse(plain.isGifOrPoll)
        assertTrue(FirestoreMapper.message("m1", "c1", data + ("editedAt" to 2L))!!.isEdited)
        // While the server hasn't confirmed the time.
        assertTrue(FirestoreMapper.message("m1", "c1", data + ("editedAt" to null))!!.isEdited)
        assertTrue(FirestoreMapper.message("m1", "c1", data + ("gif" to mapOf("id" to "1")))!!.isGifOrPoll)
        assertEquals("{}", FirestoreMapper.message("m1", "c1", data + ("formatting" to "{}"))!!.formatting)
        val deleted = FirestoreMapper.message("m1", "c1", data + mapOf("editedAt" to 2L, "deleted" to true))!!
        assertFalse(deleted.isEdited)
    }

    /** Values printed by the iPhone app's own `StickyNote.stableHash`. */
    @Test
    fun fingerprintIsTheSameAsOnTheIPhone() {
        assertEquals("50afeba6910ad01d", FormattedText.fingerprint("Hi"))
        assertEquals("dc38d55d7ee89954", FormattedText.fingerprint("Olé 🎉\nüber"))
    }

    @Test
    fun formattingStaysOnItsWords() {
        val start = FormattedText.of("Dinner at five today", wire("Dinner at five today", """{"s":10,"n":4,"b":true}"""))
        assertEquals(listOf("five"), bold(start))
        assertEquals(listOf("five"), bold(start.withText("Family dinner at five today")))
        // Two separate changes, one after the other, as when typing.
        val both = start.withText("Lunch at five today").withText("Lunch at five tomorrow")
        assertEquals(listOf("five"), bold(both))
        assertEquals(listOf("nine"), bold(start.withText("Dinner at nine today")))
        assertTrue(bold(start.withText("Dinner at today")).isEmpty())
        // Replacing words of several styles at once: no telling which was which.
        assertTrue(bold(start.withText("See you")).isEmpty())
        assertNull(start.withText("").withText("Bye").toWire())
    }

    @Test
    fun formattingFollowsTrimmedText() {
        val start = FormattedText.of("\n Hi you", wire("\n Hi you", """{"s":5,"n":3,"b":true}""", """{"s":1,"n":1,"l":"bullet"}"""))
        val trimmed = start.trimmed()
        assertEquals("Hi you", trimmed.text)
        assertEquals(listOf("you"), bold(trimmed))
        assertEquals(listOf(mapOf("s" to 0, "n" to 1, "l" to "bullet")), runs(trimmed, "p"))
        assertEquals("", FormattedText.of(" \n ", null).trimmed().text)
    }

    @Test
    fun listsFollowTheirLines() {
        val text = "Buy:\nmilk\neggs\nThanks"
        val start = FormattedText.of(text, wire(text, lines = """{"s":1,"n":2,"l":"bullet"}"""))
        fun list(new: String) = runs(start.withText(new), "p")
        assertEquals(listOf(mapOf("s" to 1, "n" to 3, "l" to "bullet")), list("Buy:\nmilk\nbread\neggs\nThanks"))
        assertEquals(listOf(mapOf("s" to 2, "n" to 2, "l" to "bullet")), list("Hi\nBuy:\nmilk\neggs\nThanks"))
        assertEquals(listOf(mapOf("s" to 1, "n" to 1, "l" to "bullet")), list("Buy:\neggs\nThanks"))
    }

    @Test
    fun savedFormattingBelongsToTheNewText() {
        val start = FormattedText.of("Hi you", wire("Hi you", """{"s":0,"n":2,"b":true,"c":"#D02020","z":"large"}"""))
        val saved = start.withText("Hi there").toWire()
        assertEquals(FormattedText.fingerprint("Hi there"), JSONObject(saved!!).getString("h"))
        assertEquals(
            listOf(mapOf("s" to 0, "n" to 2, "b" to true, "c" to "#D02020", "z" to "large")),
            runs(FormattedText.of("Hi there", saved)),
        )
    }

    @Test
    fun formattingThatDoesNotFitIsIgnored() {
        assertNull(FormattedText.of("Howdy", wire("Hello", """{"s":0,"n":5,"b":true}""")).toWire())
        assertNull(FormattedText.of("Hi", "not json").toWire())
        assertNull(FormattedText.of("Hi", null).toWire())
        assertNull(FormattedText.of("Hi", wire("Hi").replace("\"v\":1", "\"v\":2")).toWire())
        val bad = """{"s":-1,"n":2,"b":true},{"s":1,"n":${Int.MAX_VALUE},"b":true},{"n":1,"b":true},5"""
        assertNull(FormattedText.of("Hi", wire("Hi", bad)).toWire())
    }
}
