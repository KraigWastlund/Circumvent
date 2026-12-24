package com.ktw.circumvent

import com.ktw.circumvent.data.ServerErrors
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.notYetIn
import org.junit.Assert.assertEquals
import org.junit.Test

class GroupInviteTest {
    @Test
    fun someoneWhoJustJoinedIsNoLongerShownAsInvited() {
        val chat = Chat(
            id = "g1",
            memberIds = listOf("alice", "bob"),
            isGroup = true,
            createdBy = "alice",
            createdAtEpochMs = 1L,
            updatedAtEpochMs = 1L,
        )
        val invites = listOf(GroupInvite("g1", "bob"), GroupInvite("g1", "cara"))
        assertEquals(listOf("cara"), invites.notYetIn(chat).map { it.uid })
    }

    @Test
    fun serverExplanationsAreShownAsTheyAre() {
        val full = "This group is full (16 members)."
        assertEquals(full, ServerErrors.text("FAILED_PRECONDITION", full, "Fallback"))
        val gone = "That invite is no longer available."
        assertEquals(gone, ServerErrors.text("NOT_FOUND", gone, "Fallback"))
        assertEquals("Fallback", ServerErrors.text("NOT_FOUND", null, "Fallback"))
    }

    @Test
    fun rawServerErrorsAreNotShown() {
        assertEquals("Fallback", ServerErrors.text("INTERNAL", "INTERNAL", "Fallback"))
        assertEquals(ServerErrors.UNREACHABLE, ServerErrors.text("UNAVAILABLE", "UNAVAILABLE", "Fallback"))
        assertEquals("Fallback", ServerErrors.text(IllegalStateException("raw"), "Fallback"))
    }
}
