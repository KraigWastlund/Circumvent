package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.ReadMarker
import com.ktw.circumvent.util.TypingPresence
import com.ktw.circumvent.util.TypingPulse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Typing and reading write only when there is something to tell (#260). */
class FewerChatWritesTest {
    private val chat = Chat(
        id = "alice_bob",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1,
        updatedAtEpochMs = 50,
        lastMessageSenderId = "bob",
        lastMessageAtEpochMs = 50,
        lastReadAtEpochMs = mapOf("alice" to 40),
    )

    private fun message(senderId: String, at: Long, type: MessageType = MessageType.TEXT) =
        Message(id = "m$at", chatId = chat.id, senderId = senderId, type = type, text = "Hi", createdAtEpochMs = at)

    private fun mark(chat: Chat, vararg messages: Message) = ReadMarker("alice").next(chat, messages.toList())

    @Test
    fun typingIsPublishedEveryFiveSecondsAndClearedOnce() {
        val pulse = TypingPulse()
        assertFalse("nothing was published", pulse.stopped())
        assertTrue(pulse.typed(10_000))
        assertFalse(pulse.typed(14_999))
        assertTrue(pulse.typed(15_000))
        assertTrue(pulse.stopped())
        assertFalse(pulse.stopped())
        assertTrue("typing again shows right away", pulse.typed(15_100))
    }

    @Test
    fun typingStaysBetweenPulses() {
        val typingAt = mapOf("bob" to 10_000L)
        val late = 10_000L + TypingPresence.THROTTLE_MS + 3_000
        assertEquals(listOf("bob"), TypingPresence.activeTypistIds(typingAt, "alice", late))
        assertTrue(TypingPresence.activeTypistIds(typingAt, "alice", 18_501).isEmpty())
    }

    @Test
    fun olderVersionsStillShowAsTyping() {
        assertEquals(
            mapOf("bob" to 9L, "cara" to 4L, "dan" to 5L),
            TypingPresence.combined(mapOf("bob" to 9L, "cara" to 4L), olderVersions = mapOf("bob" to 2L, "dan" to 5L)),
        )
        assertEquals(20L, FirestoreMapper.typingAt(mapOf("updatedAt" to 20L)))
        assertNull(FirestoreMapper.typingAt(emptyMap()))
    }

    @Test
    fun aReadChatIsNotMarkedAgain() {
        val read = chat.copy(lastReadAtEpochMs = mapOf("alice" to 50))
        assertNull(mark(read, message("bob", 50)))
        assertNull(mark(chat.copy(lastMessageSenderId = "alice"), message("bob", 30), message("alice", 50)))
        // "Kraig added Logan" doesn't make a chat unread.
        val system = MessageType.entries.first { it.isSystem }
        assertNull(mark(read, message("bob", 60, system)))
    }

    @Test
    fun whatIsUnreadIsMarked() {
        assertNotNull(mark(chat))
        assertNotNull("first visit", mark(chat.copy(lastMessageSenderId = "alice", lastReadAtEpochMs = emptyMap())))
        val own = chat.copy(lastMessageSenderId = "alice", lastReadAtEpochMs = mapOf("alice" to 60))
        assertNotNull("marked unread", mark(own.copy(markedUnreadAtEpochMs = mapOf("alice" to 70))))
        assertNull("read after that", mark(own.copy(markedUnreadAtEpochMs = mapOf("alice" to 55))))
        // Bob's message came in while Alice was sending hers.
        assertNotNull(mark(chat.copy(lastMessageSenderId = "alice"), message("bob", 45), message("alice", 50)))
    }

    @Test
    fun aMessageIsMarkedOnceHoweverItArrives() {
        val marker = ReadMarker("alice")
        val before = chat.copy(lastMessageSenderId = "alice", lastMessageAtEpochMs = 30)
        // The message shows before the chat's own document has changed.
        val mark = marker.next(before, listOf(message("bob", 50)))
        assertNotNull(mark)
        // The time of the write isn't known yet, or this phone's clock is behind.
        assertNull(marker.next(chat, listOf(message("bob", 50))))
        assertNotNull("a newer one", marker.next(chat.copy(lastMessageAtEpochMs = 55), listOf(message("bob", 55))))
    }

    @Test
    fun aFailedMarkIsTriedAgain() {
        val marker = ReadMarker("alice")
        val mark = marker.next(chat, emptyList())!!
        assertNull(marker.next(chat, emptyList()))
        marker.failed(mark)
        assertEquals(mark, marker.next(chat, emptyList()))
    }
}
