package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.ModerationRepository
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.ui.ThreadState
import com.ktw.circumvent.ui.withAccessLost
import com.ktw.circumvent.util.ModerationLogic
import com.ktw.circumvent.util.ReportDraft
import com.ktw.circumvent.util.ReportReason
import com.ktw.circumvent.util.ReportTarget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ModerationTest {
    private fun chat(isGroup: Boolean) = Chat(
        id = "c",
        memberIds = listOf("bob", "me"),
        isGroup = isGroup,
        createdBy = "me",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 1L,
    )

    private fun message(from: String, type: MessageType = MessageType.TEXT, isDeleted: Boolean = false) =
        Message("m", "c", from, type, text = "Hi", createdAtEpochMs = 1L, isDeleted = isDeleted)

    private val target = ReportTarget("c", "bob", "Bob")

    @Test
    fun blockedPersonOnlyInOneToOneChats() {
        assertEquals("bob", ModerationLogic.blockedPerson(chat(isGroup = false), "me", listOf("bob")))
        assertNull(ModerationLogic.blockedPerson(chat(isGroup = false), "me", listOf("cara")))
        assertNull(ModerationLogic.blockedPerson(chat(isGroup = true), "me", listOf("bob")))
        assertNull(ModerationLogic.blockedPerson(null, "me", listOf("bob")))
        assertNull(ModerationLogic.blockedPerson(chat(isGroup = false), null, listOf("bob")))
    }

    @Test
    fun onlyTheGroupsCreatorCanRemoveSomeoneElse() {
        val group = chat(isGroup = true).copy(memberIds = listOf("bob", "cara", "me"))
        assertTrue(ModerationLogic.canRemove("bob", group, "me"))
        assertFalse(ModerationLogic.canRemove("me", group, "me"))
        assertFalse(ModerationLogic.canRemove("cara", group, "bob"))
        assertFalse(ModerationLogic.canRemove("gone", group, "me"))
        assertFalse(ModerationLogic.canRemove("bob", group, null))
        assertFalse(ModerationLogic.canRemove("bob", group.copy(memberIds = listOf("bob", "cara")), "me"))
        assertFalse(ModerationLogic.canRemove("bob", chat(isGroup = false), "me"))
    }

    @Test
    fun canReportOnlyOtherPeoplesLiveMessages() {
        assertTrue(ModerationLogic.canReport(message("bob"), "me"))
        assertFalse(ModerationLogic.canReport(message("me"), "me"))
        assertFalse(ModerationLogic.canReport(message("bob", isDeleted = true), "me"))
        assertFalse(ModerationLogic.canReport(message("bob", MessageType.MEMBER_ADDED), "me"))
        assertFalse(ModerationLogic.canReport(message("bob"), null))
    }

    @Test
    fun theNoteIsTrimmedAndFitsTheServerLimit() {
        assertEquals("Look at this", ModerationLogic.note("  Look at this \n"))
        assertEquals("", ModerationLogic.note("  "))
        assertEquals(ModerationLogic.MAX_NOTE_LENGTH, ModerationLogic.note("😀".repeat(900)).length)
        val shifted = ModerationLogic.note("a" + "😀".repeat(900))
        assertEquals("no half emoji", ModerationLogic.MAX_NOTE_LENGTH - 1, shifted.length)
    }

    /** Wire values shared with REPORT_REASONS in firebase/functions/src/moderation.ts. */
    @Test
    fun theRequestMatchesTheServer() {
        assertEquals(
            listOf("harassment", "sexual", "violence", "spam", "other"),
            ReportReason.entries.map { it.wireValue },
        )
        assertEquals(
            mapOf("chatId" to "c", "uid" to "bob", "messageId" to null, "reason" to "spam", "note" to "Ads"),
            ModerationRepository.reportRequest(target, ReportReason.SPAM, " Ads "),
        )
        assertEquals(
            "m",
            ModerationRepository.reportRequest(target.copy(messageId = "m"), ReportReason.OTHER, "")["messageId"],
        )
    }

    @Test
    fun aReportNeedsAReasonAndIsSentOnce() {
        val draft = ReportDraft(target)
        assertFalse(draft.canSend)
        val ready = draft.copy(reason = ReportReason.OTHER)
        assertTrue(ready.canSend)
        assertFalse(ready.copy(isSending = true).canSend)
        assertFalse(ready.copy(isSent = true).canSend)
    }

    @Test
    fun losingAccessClosesTheReport() {
        val state = ThreadState(chat = chat(isGroup = true), report = ReportDraft(target))
        assertNull(state.withAccessLost(true).report)
    }

    @Test
    fun readsTheBlockList() {
        assertEquals(listOf("bob", "cara"), FirestoreMapper.blockedUids(mapOf("uids" to listOf("bob", 3, "", "cara"))))
        assertEquals(emptyList<String>(), FirestoreMapper.blockedUids(emptyMap()))
    }
}
