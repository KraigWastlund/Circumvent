package com.ktw.circumvent

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.ReadReceipt
import com.ktw.circumvent.model.Tapback
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DomainModelTest {
    @Test
    fun tapbackEmojiMapping() {
        assertEquals("👍", Tapback.THUMBS_UP.emoji)
        assertEquals("❤️", Tapback.HEART.emoji)
        assertEquals("😂", Tapback.LAUGH.emoji)
        assertEquals(
            listOf("👍", "❤️", "😂", "👎", "😮", "😢", "🙏", "🎉", "👏"),
            Tapback.quickPicks.map { it.emoji },
        )
        Tapback.quickPicks.forEach {
            assertEquals(it, Tapback.fromWire(it.wireValue))
            assertEquals(it, Tapback.fromWire(it.emoji))
        }
        listOf("🔥", "👍🏽", "☺️", "1️⃣", "🇺🇸", "👨‍👩‍👧‍👦", "👩🏽‍❤️‍💋‍👨🏽", "🏴󠁧󠁢󠁥󠁮󠁧󠁿").forEach {
            assertEquals(it, Tapback.fromWire(it)?.emoji)
        }
        listOf("", "5", "日", "🎉🎉", "🎉 ", "🎉\n", "🇺").forEach { assertNull(it, Tapback.fromWire(it)) }
        assertEquals(Tapback.HEART, Tapback.fromWire("heart"))
        assertNull(Tapback.fromWire("fire"))
    }

    @Test
    fun messageTypeWireValues() {
        assertEquals("text", MessageType.TEXT.wireValue)
        assertEquals("image", MessageType.IMAGE.wireValue)
        assertEquals("video", MessageType.VIDEO.wireValue)
        assertEquals(MessageType.VIDEO, MessageType.fromWire("video"))
        assertEquals(MessageType.AUDIO, MessageType.fromWire("audio"))
        assertNull(MessageType.fromWire("sticker"))
    }

    @Test
    fun chatMembershipAndTitle() {
        val chat = Chat(
            id = "chat-1",
            memberIds = listOf("alice", "bob"),
            title = "Family",
            createdBy = "alice",
            createdAtEpochMs = 1L,
            updatedAtEpochMs = 2L,
        )

        assertTrue(chat.isMember("alice"))
        assertFalse(chat.isMember("cara"))
        assertEquals("Family", chat.displayTitle)

        val untitled = chat.copy(title = "  ")
        assertEquals("Chat", untitled.displayTitle)
    }

    @Test
    fun previewTextHelpers() {
        assertEquals("Dinner at 6", MessageHelpers.previewText(sampleMessage(MessageType.TEXT, "  Dinner at 6  ")))
        assertEquals("New message", MessageHelpers.previewText(sampleMessage(MessageType.TEXT, "   ")))
        assertEquals("Photo", MessageHelpers.previewText(sampleMessage(MessageType.IMAGE)))
        assertEquals("Video", MessageHelpers.previewText(sampleMessage(MessageType.VIDEO)))
        assertEquals("Voice message", MessageHelpers.previewText(sampleMessage(MessageType.AUDIO)))
    }

    @Test
    fun tapbackAndReadReceiptHelpers() {
        val original = sampleMessage(MessageType.TEXT, "Hi")
        val reacted = MessageHelpers.applyingTapback(original, Tapback.HEART, "bob")
        assertEquals(Tapback.HEART, reacted.tapbacks["bob"])

        val cleared = MessageHelpers.removingTapback(reacted, "bob")
        assertNull(cleared.tapbacks["bob"])

        val read = MessageHelpers.markingRead(original, "bob", 50L)
        assertTrue(MessageHelpers.isRead(read, "bob"))
        assertEquals(listOf(ReadReceipt("bob", 50L)), read.readReceipts)

        val updatedRead = MessageHelpers.markingRead(read, "bob", 80L)
        assertEquals(1, updatedRead.readReceipts.size)
        assertEquals(80L, updatedRead.readReceipts.first().readAtEpochMs)
    }

    private fun sampleMessage(type: MessageType, text: String? = null): Message =
        Message(
            id = "msg-1",
            chatId = "chat-1",
            senderId = "alice",
            type = type,
            text = text,
            mediaPath = if (type == MessageType.TEXT) null else "chats/chat-1/media/file",
            createdAtEpochMs = 10L,
        )
}
