package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.ui.ChatListStatus
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.util.ChatNotificationTag
import com.ktw.circumvent.util.ReadReceiptLogic
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HideChatTest {
    private val chat = Chat(
        id = "c1",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1,
        updatedAtEpochMs = 50,
        lastMessageText = "Hi",
        lastMessageSenderId = "bob",
        lastMessageAtEpochMs = 50,
    )
    private val hidden = chat.copy(hiddenAtEpochMs = mapOf("alice" to 51))

    @Test
    fun isHiddenOnlyForThatPersonUntilTheNextMessage() {
        assertFalse(chat.isHiddenFor("alice"))
        assertTrue(hidden.isHiddenFor("alice"))
        assertFalse(hidden.isHiddenFor("bob"))
        assertFalse(hidden.copy(lastMessageAtEpochMs = 52).isHiddenFor("alice"))
        assertTrue(hidden.copy(lastMessageAtEpochMs = null).isHiddenFor("alice"))
    }

    @Test
    fun theListLeavesItOutButTheAppStillKnowsIt() {
        val other = chat.copy(id = "c2")
        val session = SessionState(uid = "alice", chats = listOf(hidden, other), chatsLoaded = true)
        assertEquals(listOf(other), session.listedChats)
        assertEquals(2, session.chats.size)
        assertEquals(ChatListStatus.EMPTY, session.copy(chats = listOf(hidden)).chatListStatus)
        val answered = hidden.copy(lastMessageAtEpochMs = 60)
        assertEquals(listOf(answered), session.copy(chats = listOf(answered)).listedChats)
    }

    @Test
    fun isNotUnreadWhileHidden() {
        assertTrue(ReadReceiptLogic.isUnread(chat, "alice"))
        assertFalse(ReadReceiptLogic.isUnread(hidden, "alice"))
        assertTrue(ReadReceiptLogic.isUnread(hidden.copy(lastMessageAtEpochMs = 52), "alice"))
        assertEquals(0, ReadReceiptLogic.otherUnreadCount(listOf(hidden), openChatId = "c2", currentUid = "alice"))
    }

    @Test
    fun clearsNotificationsOfTheMessagesHiddenWithIt() {
        assertTrue(ChatNotificationTag("c1", 50, "m1").isStale(hidden, "alice", badged = true))
        assertFalse(ChatNotificationTag("c1", 52, "m2").isStale(hidden, "alice", badged = true))
        assertFalse(ChatNotificationTag("c1", 50, "m1").isStale(hidden, "bob", badged = true))
    }

    @Test
    fun readsTheField() {
        val at = Timestamp(7, 0)
        val data = mapOf(
            "memberIds" to listOf("alice", "bob"), "createdBy" to "alice", "createdAt" to at, "updatedAt" to at,
            "hiddenAt" to mapOf("alice" to at),
        )
        assertEquals(mapOf("alice" to 7_000L), FirestoreMapper.chat("c1", data)?.hiddenAtEpochMs)
        assertEquals(emptyMap<String, Long>(), FirestoreMapper.chat("c1", data - "hiddenAt")?.hiddenAtEpochMs)
    }
}
