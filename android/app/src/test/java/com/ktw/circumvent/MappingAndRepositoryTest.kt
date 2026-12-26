package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.util.ChatIdentity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MappingAndRepositoryTest {
    @Test
    fun chatMappingKeepsM2Fields() {
        val chat = FirestoreMapper.chat(
            "alice_bob",
            mapOf(
                "memberIds" to listOf("alice", "bob"),
                "memberPhones" to mapOf("alice" to "+15550100100", "bob" to "+15550100101"),
                "isGroup" to false,
                "dmKey" to "alice_bob",
                "createdBy" to "alice",
                "createdAt" to 10L,
                "updatedAt" to 20L,
                "lastMessageText" to "Hi",
                "lastMessageSenderId" to "bob",
                "lastMessageAt" to 20L,
                "typingAt" to mapOf("bob" to 20L),
                "lastReadAt" to mapOf("alice" to 20L),
                "mutedBy" to mapOf("alice" to true),
            ),
        )

        assertEquals("alice_bob", chat?.id)
        assertEquals("bob", chat?.lastMessageSenderId)
        assertEquals(listOf("bob"), chat?.typingUserIds)
        assertEquals(20L, chat?.lastReadAtEpochMs?.get("alice"))
        assertEquals(true, chat?.mutedBy?.get("alice"))
        // Older chats still have numbers stored; none may reach the app's screens.
        assertFalse(chat.toString().contains("+1555"))
    }

    @Test
    fun groupInviteMapping() {
        val invite = FirestoreMapper.groupInvite(
            mapOf("chatId" to "g1", "uid" to "bob", "inviterName" to "Alice", "title" to "Family", "createdAt" to 10L),
        )
        assertEquals("Alice invited you to “Family”", invite?.message)
        assertEquals(
            "Someone invited you to a group",
            FirestoreMapper.groupInvite(mapOf("chatId" to "g1", "uid" to "bob"))?.message,
        )
        assertNull(FirestoreMapper.groupInvite(mapOf("uid" to "bob")))
    }

    @Test
    fun mediaMessageMapping() {
        val message = FirestoreMapper.message(
            "m1",
            "c1",
            mapOf(
                "senderId" to "alice",
                "type" to "video",
                "createdAt" to 30L,
                "mediaPath" to "chats/c1/media/alice/m1.mp4",
                "thumbnailPath" to "chats/c1/media/alice/m1_thumb.jpg",
                "width" to 720L,
                "height" to 1280L,
                "durationSeconds" to 12L,
                "sizeBytes" to 4_000_000L,
                "contentType" to "video/mp4",
            ),
        )
        assertEquals("chats/c1/media/alice/m1_thumb.jpg", message?.thumbnailPath)
        assertEquals(720, message?.width)
        assertEquals(1280, message?.height)
        assertEquals(12.0, message?.durationSeconds!!, 0.0)
        assertEquals(4_000_000L, message.sizeBytes)
        assertEquals("video/mp4", message.contentType)
    }

    @Test
    fun messageIsAwaitingServerOnlyUntilItsTimestampIsSet() {
        val unsent = mapOf("senderId" to "alice", "type" to "text", "text" to "Hello", "createdAt" to null)
        assertTrue(FirestoreMapper.isAwaitingServer(unsent))
        // Still being sent, and already has a reaction.
        assertTrue(FirestoreMapper.isAwaitingServer(unsent + ("reactions" to mapOf("alice" to "heart"))))
        // Delivered, with only a reaction waiting to be saved.
        val delivered = unsent + mapOf("createdAt" to 30L, "reactions" to mapOf("alice" to "heart"))
        assertFalse(FirestoreMapper.isAwaitingServer(delivered))
        assertFalse(FirestoreMapper.isAwaitingServer(unsent - "createdAt"))
    }

    @Test
    fun messageMappingKeepsSendingFlag() {
        // `createdAt` as Firestore estimates it while the message is on its way.
        val data = mapOf("senderId" to "alice", "type" to "text", "text" to "Hello", "createdAt" to Timestamp(30, 0))
        val sending = FirestoreMapper.message("m1", "c1", data, isSending = true)
        assertEquals(true, sending?.isSending)
        assertEquals(30_000L, sending?.createdAtEpochMs)
        assertEquals(false, FirestoreMapper.message("m1", "c1", data)?.isSending)
    }

    @Test
    fun messageAndProfileMapping() {
        val message = FirestoreMapper.message(
            "m1",
            "c1",
            mapOf(
                "senderId" to "alice",
                "type" to "text",
                "text" to "Hello",
                "createdAt" to 30L,
                "reactions" to mapOf("bob" to "heart"),
                "readBy" to mapOf("bob" to 30L),
            ),
        )
        assertEquals("Hello", message?.text)
        assertEquals(Tapback.HEART, message?.tapbacks?.get("bob"))
        assertEquals("bob", message?.readReceipts?.first()?.userId)
        assertEquals(MessageType.TEXT, message?.type)

        val profile = FirestoreMapper.userProfile(
            "alice",
            mapOf(
                "uid" to "alice",
                "phoneNumber" to "+15550100100",
                "displayName" to "Alice",
                "avatarColor" to "#2E6150",
                "fcmTokens" to mapOf("android" to "token-1"),
                "createdAt" to 30L,
                "updatedAt" to 30L,
            ),
        )
        assertEquals("Alice", profile?.displayName)
        assertEquals("token-1", profile?.fcmTokens?.get("android"))
        assertEquals("A", profile?.initials)

        val lookup = FirestoreMapper.phoneLookup(
            "+15550100100",
            mapOf("uid" to "alice", "displayName" to "Alice"),
        )
        assertEquals("alice", lookup?.uid)
    }

    @Test
    fun profilesReadTheFontColor() {
        val data = mapOf("phoneNumber" to "+15550100100", "displayName" to "Dad", "createdAt" to 1L, "updatedAt" to 1L)
        val picked = data + ("bubbleTextColor" to "#FFE680")
        assertEquals("#FFE680", FirestoreMapper.userProfile("u", picked)?.bubbleTextColor)
        assertEquals("#FFE680", FirestoreMapper.publicProfile("u", picked)?.bubbleTextColor)
        for (auto in listOf(data, data + ("bubbleTextColor" to null))) {
            assertNull(FirestoreMapper.userProfile("u", auto)!!.bubbleTextColor)
            assertNull(FirestoreMapper.publicProfile("u", auto)!!.bubbleTextColor)
        }
    }

    @Test
    fun profileReadsReactionCounts() {
        val data = mapOf("phoneNumber" to "+15550100100", "displayName" to "Dad", "createdAt" to 1L, "updatedAt" to 1L)
        assertEquals(emptyMap<Tapback, Int>(), FirestoreMapper.userProfile("u", data)?.reactionCounts)
        val counts = mapOf("heart" to 3L, "🎉" to 2L, "fire" to 9L, "laugh" to "x", "👏" to 0L)
        assertEquals(
            mapOf(Tapback.HEART to 3, Tapback.PARTY to 2),
            FirestoreMapper.userProfile("u", data + ("reactionCounts" to counts))?.reactionCounts,
        )
    }

    @Test
    fun incompleteDocumentsAreRejected() {
        assertNull(FirestoreMapper.chat("x", mapOf("memberIds" to listOf("a"))))
        assertNull(FirestoreMapper.message("m", "c", mapOf("senderId" to "a")))
        assertNull(FirestoreMapper.userProfile("a", mapOf("displayName" to "A")))
        assertNull(FirestoreMapper.phoneLookup("+15550100100", mapOf("uid" to "a")))
    }

    @Test
    fun openChatDedupesRecipientsAndBuildsDirectIdentity() {
        val recipients = listOf(
            PhoneLookup("+15550100101", "bob", "Bob"),
            PhoneLookup("+15550100101", "bob", "Bob"),
            PhoneLookup("+15550100100", "alice", "Alice"),
        )
        val unique = recipients.distinctBy { it.uid }.filter { it.uid != "alice" }
        assertEquals(1, unique.size)
        val memberIds = ChatIdentity.sortedMemberIds(listOf("alice") + unique.map { it.uid })
        assertEquals(listOf("alice", "bob"), memberIds)
        assertEquals("alice_bob", ChatIdentity.dmKey(memberIds[0], memberIds[1]))
        assertTrue(ChatIdentity.isDirectChat(memberIds, null))
    }

    @Test
    fun chatListSortPrefersNewestUpdatedAt() {
        val first = sampleChat("a", 5)
        val second = sampleChat("b", 9)
        assertEquals(listOf("b", "a"), ChatIdentity.sortedChats(listOf(first, second)).map { it.id })
    }

    private fun sampleChat(id: String, updatedAt: Long) = Chat(
        id = id,
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = updatedAt,
    )
}
