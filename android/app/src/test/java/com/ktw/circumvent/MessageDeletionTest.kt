package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.ReadReceipt
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.util.MessageDeletion
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.RelativeTimestamp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale

class MessageDeletionTest {
    private val zone = ZoneId.of("America/Denver")

    private fun text(id: String, from: String, at: Long = 1_000L) =
        Message(id, "c1", from, MessageType.TEXT, "Hi $id", createdAtEpochMs = at)

    private fun photo(id: String, from: String) = Message(
        id = id,
        chatId = "c1",
        senderId = from,
        type = MessageType.IMAGE,
        mediaPath = "chats/c1/media/$from/$id.jpg",
        thumbnailPath = "chats/c1/media/$from/${id}_thumb.jpg",
        createdAtEpochMs = 1_000L,
    )

    private fun tombstone(id: String, from: String, deletedAt: Long? = 2_000L) = Message(
        id, "c1", from, MessageType.TEXT,
        createdAtEpochMs = 1_000L, isDeleted = true, deletedAtEpochMs = deletedAt, deletedBy = from,
    )

    private fun chat(lastMessageAt: Long?) = Chat(
        id = "c1",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 3L,
        lastMessageAtEpochMs = lastMessageAt,
    )

    private fun ms(year: Int, month: Int, day: Int, hour: Int, minute: Int): Long =
        LocalDateTime.of(year, month, day, hour, minute).atZone(zone).toInstant().toEpochMilli()

    @Test
    fun onlyTheSenderCanDeleteOnce() {
        assertTrue(MessageDeletion.canDelete(text("m1", "alice"), "alice"))
        assertTrue(MessageDeletion.canDelete(photo("p1", "alice"), "alice"))
        assertFalse(MessageDeletion.canDelete(text("m1", "alice"), "bob"))
        assertFalse(MessageDeletion.canDelete(text("m1", "alice"), null))
        assertFalse(MessageDeletion.canDelete(text("m1", ""), ""))
        assertFalse(MessageDeletion.canDelete(tombstone("m1", "alice"), "alice"))
    }

    @Test
    fun tombstoneNamesTheDeleter() {
        val dead = tombstone("m1", "kraig")
        assertEquals("Message deleted by Kraig", MessageDeletion.tombstoneText(dead, mapOf("kraig" to "Kraig")))
        assertEquals(
            "Message deleted by Kraig",
            MessageDeletion.tombstoneText(dead.copy(deletedBy = null), mapOf("kraig" to "Kraig")),
        )
        assertEquals("Message deleted", MessageDeletion.tombstoneText(dead, emptyMap()))
        assertEquals("Message deleted", MessageDeletion.tombstoneText(dead, mapOf("kraig" to "  ")))
        assertEquals("Message deleted", MessageHelpers.previewText(dead))
        assertNull(MessageHelpers.copyableText(dead))
    }

    @Test
    fun tombstoneTimeIsWhenItWasDeleted() {
        val now = ms(2026, 12, 23, 12, 0)
        fun time(deletedAt: Long?) = MessageDeletion.tombstoneTimeText(
            tombstone("m1", "kraig", deletedAt).copy(createdAtEpochMs = ms(2026, 12, 23, 8, 5)), now, zone, Locale.US,
        )
        assertEquals("Deleted 11:48 AM", time(ms(2026, 12, 23, 11, 48)))
        assertEquals("Deleted Yesterday 11:48 PM", time(ms(2026, 12, 22, 23, 48)))
        // Not confirmed by the server yet.
        assertEquals("Deleted 8:05 AM", time(null))
    }

    @Test
    fun messageStampByAge() {
        // A Wednesday; the week starts on Sunday, December 20.
        val now = ms(2026, 12, 23, 12, 0)
        fun stamp(at: Long, nowMs: Long = now) = RelativeTimestamp.messageStamp(at, nowMs, zone, Locale.US)
        assertEquals("12:01 PM", stamp(now + 60_000))
        assertEquals("Monday 9:00 AM", stamp(ms(2026, 12, 21, 9, 0)))
        assertEquals("Sunday 9:00 AM", stamp(ms(2026, 12, 20, 9, 0)))
        assertEquals("Dec 19 9:00 AM", stamp(ms(2026, 12, 19, 9, 0)))
        assertEquals("Dec 31, 2025 9:00 AM", stamp(ms(2025, 12, 31, 9, 0)))
        // Earlier this week, more than three days ago.
        assertEquals("Sunday 9:00 AM", stamp(ms(2026, 12, 20, 9, 0), ms(2026, 12, 26, 12, 0)))
        // Up to three days ago, in the week before.
        assertEquals("Friday 9:00 AM", stamp(ms(2026, 12, 18, 9, 0), ms(2026, 12, 21, 12, 0)))
    }

    @Test
    fun previewChangesOnlyForTheLatestMessage() {
        val first = text("m1", "alice", at = 1)
        val last = text("m2", "alice", at = 2)
        val messages = listOf(first, last)
        fun preview(message: Message, name: String? = "Alice", list: List<Message> = messages, lastAt: Long? = 2L) =
            MessageDeletion.chatPreviewAfterDeleting(message, list, chat(lastAt), name)

        assertEquals("Message deleted by Alice", preview(last))
        assertEquals("Message deleted", preview(last, name = null))
        assertEquals("Message deleted by Alice", preview(last, lastAt = null))
        assertNull(preview(first))
        // "Kraig added Logan" after it isn't in the preview.
        assertEquals("Message deleted by Alice", preview(last, list = messages + text("s1", "system", at = 3)))
        // The latest is one this app can't show.
        assertNull(preview(last, lastAt = 5L))
        assertEquals(280, preview(last, name = "A".repeat(400))?.length)
    }

    @Test
    fun clearsEverythingButTheTombstoneFields() {
        val kept = setOf("senderId", "type", "createdAt", "deleted", "deletedAt", "deletedBy")
        assertTrue(MessageDeletion.clearedFields.none { it in kept })
        assertTrue(
            MessageDeletion.clearedFields.containsAll(
                listOf("game", "text", "mediaPath", "thumbnailPath", "waveform", "gif", "poll", "votes", "reactions", "readBy", "playedBy"),
            ),
        )
    }

    @Test
    fun removesOnlyFilesInTheSendersFolder() {
        val photo = photo("p1", "alice")
        assertEquals(
            listOf("chats/c1/media/alice/p1.jpg", "chats/c1/media/alice/p1_thumb.jpg"),
            MessageDeletion.storagePathsToDelete(photo),
        )
        assertEquals(emptyList<String>(), MessageDeletion.storagePathsToDelete(text("m1", "alice")))
        assertEquals(
            emptyList<String>(),
            MessageDeletion.storagePathsToDelete(
                photo.copy(
                    mediaPath = "chats/c1/media/bob/p1.jpg",
                    thumbnailPath = "chats/c1/media/alice/sub/p1.jpg",
                ),
            ),
        )
    }

    @Test
    fun mapperIgnoresContentLeftInADeletedMessage() {
        val data = mapOf(
            "senderId" to "alice",
            "type" to "image",
            "createdAt" to 1_000L,
            "deleted" to true,
            "deletedAt" to 2_000L,
            "deletedBy" to "alice",
            "mediaPath" to "chats/c1/media/alice/m1.jpg",
            "text" to "should not show",
            "reactions" to mapOf("bob" to "heart"),
            "readBy" to mapOf("bob" to 2_000L),
        )
        val message = FirestoreMapper.message("m1", "c1", data)!!
        assertTrue(message.isDeleted)
        assertEquals(2_000L, message.deletedAtEpochMs)
        assertEquals("alice", message.deletedBy)
        assertNull(message.text)
        assertNull(message.mediaPath)
        assertEquals(emptyMap<String, Tapback>(), message.tapbacks)
        assertEquals(emptyList<ReadReceipt>(), message.readReceipts)

        // A kind this version doesn't know shows once it is deleted, but not before.
        assertTrue(FirestoreMapper.message("m1", "c1", data + ("type" to "hologram"))!!.isDeleted)
        assertNull(FirestoreMapper.message("m1", "c1", data + ("type" to "hologram") - "deleted"))
        assertFalse(FirestoreMapper.message("m1", "c1", data - "deleted")!!.isDeleted)
    }

    @Test
    fun statusMovesToTheMessageBefore() {
        val live = text("m1", "alice")
        val dead = tombstone("m2", "alice")
        val messages = listOf(live, dead)
        fun status(message: Message) =
            ReadReceiptLogic.statusText(message, messages, chat(1_000L), "alice", emptyMap())
        assertNull(status(dead))
        assertEquals("Delivered", status(live))
    }
}
