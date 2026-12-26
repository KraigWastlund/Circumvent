package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PinnedChats
import com.ktw.circumvent.model.moved
import com.ktw.circumvent.ui.ChatListStatus
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.ui.pinnedAvatarSize
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PinnedChatsTest {
    private fun chat(id: String) = Chat(
        id = id,
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1,
        updatedAtEpochMs = 50,
        lastMessageAtEpochMs = 50,
    )

    @Test
    fun readsTheSharedDocument() {
        assertEquals(PinnedChats(emptyList(), 4), FirestoreMapper.pinnedChats(emptyMap<String, Any>()))
        assertEquals(
            PinnedChats(listOf("b", "a"), 5),
            FirestoreMapper.pinnedChats(mapOf("pinnedChatIds" to listOf("b", "a", "b", "", 7), "pinnedColumns" to 5L)),
        )
        assertEquals(4, FirestoreMapper.pinnedChats(mapOf("pinnedColumns" to 9L)).columns)
    }

    @Test
    fun pinnedChatsAreInTheGridOnly() {
        val hidden = chat("c").copy(hiddenAtEpochMs = mapOf("alice" to 51))
        val session = SessionState(
            uid = "alice",
            chats = listOf(chat("a"), chat("b"), hidden, chat("d")),
            pins = PinnedChats(listOf("d", "left", "c", "a")),
        )
        assertEquals(listOf("d", "a"), session.pinnedChats.map { it.id })
        assertEquals(listOf("b"), session.unpinnedChats.map { it.id })
        val allPinned = session.copy(pins = PinnedChats(listOf("a", "b", "d")))
        assertTrue(allPinned.unpinnedChats.isEmpty())
        assertEquals(ChatListStatus.LIST, allPinned.chatListStatus)
    }

    @Test
    fun aNewOrderKeepsPinsThatAreNotShown() {
        val pins = PinnedChats(listOf("d", "left", "c", "a"), 3)
        assertEquals(PinnedChats(listOf("a", "left", "c", "d"), 3), pins.reordered(listOf("a", "d")))
        assertEquals(pins, pins.reordered(listOf("d", "a")))
        // Unpinned on another device just now.
        assertEquals(pins.copy(chatIds = listOf("a", "left", "c", "d")), pins.reordered(listOf("a", "gone", "d")))
    }

    @Test
    fun movesOverTheOthers() {
        assertEquals(listOf("b", "c", "a"), listOf("a", "b", "c").moved(0, 2))
        assertEquals(listOf("c", "a", "b"), listOf("a", "b", "c").moved(2, 0))
    }

    @Test
    fun avatarsScaleWithTheColumns() {
        assertEquals(listOf(86, 65, 52), listOf(3, 4, 5).map { pinnedAvatarSize(360.dp / it) })
        assertEquals(96, pinnedAvatarSize(300.dp))
    }
}
