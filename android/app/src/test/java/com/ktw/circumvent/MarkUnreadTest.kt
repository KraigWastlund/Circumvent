package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.util.ReadReceiptLogic
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MarkUnreadTest {
    private val read = Chat(
        id = "c1",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1,
        updatedAtEpochMs = 50,
        lastMessageText = "Hi",
        lastMessageSenderId = "bob",
        lastMessageAtEpochMs = 50,
        lastReadAtEpochMs = mapOf("alice" to 60, "bob" to 60),
    )

    @Test
    fun isUnreadUntilReadAgain() {
        assertFalse(ReadReceiptLogic.isUnread(read, "alice"))
        val marked = read.copy(markedUnreadAtEpochMs = mapOf("alice" to 70))
        assertTrue(ReadReceiptLogic.isUnread(marked, "alice"))
        assertFalse(ReadReceiptLogic.isUnread(marked, "bob"))
        assertFalse(ReadReceiptLogic.isUnread(marked.copy(lastReadAtEpochMs = mapOf("alice" to 80)), "alice"))
        assertEquals(1, ReadReceiptLogic.otherUnreadCount(listOf(marked), openChatId = "c2", currentUid = "alice"))
    }

    @Test
    fun worksAfterAnOwnMessageButNotWithoutMessages() {
        val own = read.copy(lastMessageSenderId = "alice", markedUnreadAtEpochMs = mapOf("alice" to 70))
        assertTrue(ReadReceiptLogic.isUnread(own, "alice"))
        assertTrue(ReadReceiptLogic.isUnread(own.copy(lastReadAtEpochMs = emptyMap()), "alice"))
        assertFalse(ReadReceiptLogic.isUnread(own.copy(lastMessageAtEpochMs = null), "alice"))
    }

    @Test
    fun readsTheField() {
        val at = Timestamp(7, 0)
        val data = mapOf(
            "memberIds" to listOf("alice", "bob"), "createdBy" to "alice", "createdAt" to at, "updatedAt" to at,
            "markedUnreadAt" to mapOf("alice" to at),
        )
        assertEquals(mapOf("alice" to 7_000L), FirestoreMapper.chat("c1", data)?.markedUnreadAtEpochMs)
        assertEquals(emptyMap<String, Long>(), FirestoreMapper.chat("c1", data - "markedUnreadAt")?.markedUnreadAtEpochMs)
    }
}
