package com.ktw.circumvent

import com.ktw.circumvent.data.ChatAccess
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.ui.ChatInfoState
import com.ktw.circumvent.ui.GroupNameField
import com.ktw.circumvent.ui.ThreadState
import com.ktw.circumvent.ui.withAccessLost
import com.ktw.circumvent.ui.withFailedLeave
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatAccessTest {
    private fun group(vararg members: String) = Chat(
        id = "g",
        memberIds = members.toList(),
        isGroup = true,
        title = "Family",
        createdBy = "bob",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 1L,
    )

    private fun server(chat: Chat?) = Reading.Value(chat, fromCache = false)
    private fun cached(chat: Chat?) = Reading.Value(chat, fromCache = true)
    private val info = ChatInfoState(GroupNameField("Family"))

    @Test
    fun theServerDecidesWhetherAccessIsLost() {
        assertFalse(ChatAccess.isLost(false, server(group("alice", "bob")), "alice"))
        assertTrue(ChatAccess.isLost(false, server(group("bob")), "alice"))
        assertTrue(ChatAccess.isLost(false, server(null), "alice"))
        assertFalse("added back", ChatAccess.isLost(true, server(group("alice", "bob")), "alice"))
    }

    @Test
    fun beingOfflineChangesNothing() {
        for (wasLost in listOf(false, true)) {
            assertEquals(wasLost, ChatAccess.isLost(wasLost, Reading.Unresolved, "alice"))
            assertEquals(wasLost, ChatAccess.isLost(wasLost, cached(group("bob")), "alice"))
            assertEquals(wasLost, ChatAccess.isLost(wasLost, cached(group("alice", "bob")), "alice"))
        }
    }

    @Test
    fun errorsHideTheRawPermissionText() {
        assertEquals(
            "Couldn't send that message. You can't do that in this chat right now.",
            ChatAccess.errorText("send that message", denied = true, message = "PERMISSION_DENIED: Missing permissions."),
        )
        assertEquals(
            "Couldn't send that message. Too long.",
            ChatAccess.errorText("send that message", denied = false, message = "Too long."),
        )
    }

    @Test
    fun losingAccessKeepsTheChatAndClosesInfo() {
        val chat = group("alice", "bob")
        val lost = ThreadState(chat = chat, info = info, error = "Couldn't send").withAccessLost(true)
        assertTrue(lost.accessLost)
        assertEquals(chat, lost.chat)
        assertNull(lost.info)
        assertNull(lost.error)
        assertFalse(lost.withAccessLost(false).accessLost)
    }

    @Test
    fun leavingKeepsInfoOpenUntilItIsDone() {
        val leaving = ThreadState(chat = group("alice", "bob"), info = info.copy(isLeaving = true))
        assertNotNull(leaving.withAccessLost(true).info)

        val failed = leaving.withFailedLeave()
        assertFalse(failed.left)
        assertEquals(false, failed.info?.isLeaving)
        assertEquals("Couldn't leave the group. Check your connection and try again.", failed.info?.error)

        // The server has it, but its answer didn't get through.
        assertTrue(leaving.withAccessLost(true).withFailedLeave().left)
    }
}
