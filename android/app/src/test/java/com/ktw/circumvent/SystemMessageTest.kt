package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.util.ReadReceiptLogic
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Kraig added Logan" lines written by the onChatMemberAdded Cloud Function. */
class SystemMessageTest {
    private fun memberAdded(text: String? = "Kraig added Logan"): Message =
        FirestoreMapper.message(
            "memberAdded_e1",
            "g1",
            mapOf(
                "senderId" to "system",
                "type" to "memberAdded",
                "text" to text,
                "addedIds" to listOf("logan"),
                "actorId" to "kraig",
                "createdAt" to 20L,
            ),
        )!!

    @Test
    fun mapsFromFirestore() {
        val message = memberAdded()
        assertEquals(MessageType.MEMBER_ADDED, message.type)
        assertEquals("Kraig added Logan", MessageHelpers.previewText(message))
        assertEquals(20L, message.createdAtEpochMs)
    }

    @Test
    fun onlyMemberAddedIsSystem() {
        assertTrue(MessageType.MEMBER_ADDED.isSystem)
        assertFalse(MessageType.entries.any { it != MessageType.MEMBER_ADDED && it.isSystem })
    }

    @Test
    fun missingTextStillReads() {
        assertEquals("Someone was added", MessageHelpers.previewText(memberAdded(null)))
        assertEquals("Someone was added", MessageHelpers.previewText(memberAdded("  ")))
    }

    @Test
    fun deliveredStaysOnMyLastMessage() {
        val mine = Message("m1", "g1", "kraig", MessageType.TEXT, "Hi", createdAtEpochMs = 10L)
        assertEquals("m1", ReadReceiptLogic.latestOutgoing(listOf(mine, memberAdded()), "kraig")?.id)
    }
}
