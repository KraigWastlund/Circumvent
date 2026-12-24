package com.ktw.circumvent

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.util.ChatNotificationTag
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatNotificationTagTest {
    private val chat = Chat(
        id = "alice_bob",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1,
        updatedAtEpochMs = 1,
    )
    private val tag = ChatNotificationTag("alice_bob", 1700, "m1")

    @Test
    fun matchesTheTagThePushFunctionSends() {
        assertEquals("chat/alice_bob/1700/m1", tag.toString())
        assertEquals(tag, ChatNotificationTag.parse("chat/alice_bob/1700/m1"))
        assertEquals(ChatNotificationTag("c1", null, "x"), ChatNotificationTag.parse("chat/c1/-/x"))
        assertNull(ChatNotificationTag.parse(null))
        assertNull(ChatNotificationTag.parse("FCM-Notification:12345"))
        assertNull(ChatNotificationTag.parse("chat//1/m"))
    }

    @Test
    fun staleOnceItsMessageIsRead() {
        fun readAt(ms: Long) = chat.copy(lastReadAtEpochMs = mapOf("bob" to ms))
        assertFalse(tag.isStale(chat, "bob", badged = true))
        assertFalse(tag.isStale(readAt(1699), "bob", badged = true))
        assertTrue(tag.isStale(readAt(1700), "bob", badged = true))
        assertFalse(tag.isStale(readAt(1800), "alice", badged = true))
        assertFalse(tag.isStale(readAt(1800).copy(id = "other"), "bob", badged = true))
        // A join request waits until its chat is opened.
        assertFalse(tag.copy(sentAtEpochMs = null).isStale(readAt(1800), "bob", badged = true))
    }

    @Test
    fun mutedChatKeepsOnlyNotificationsWithoutADot() {
        val muted = chat.copy(mutedBy = mapOf("bob" to true))
        assertTrue(tag.isStale(muted, "bob", badged = true))
        assertFalse(tag.isStale(muted, "bob", badged = false))
    }
}
