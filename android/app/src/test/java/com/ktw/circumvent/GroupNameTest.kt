package com.ktw.circumvent

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.ui.ChatInfoState
import com.ktw.circumvent.ui.GroupNameField
import com.ktw.circumvent.ui.ThreadState
import com.ktw.circumvent.ui.closingInfoAfterSave
import com.ktw.circumvent.ui.withFailedNameSave
import com.ktw.circumvent.ui.withInfoError
import com.ktw.circumvent.util.ChatIdentity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GroupNameTest {
    private fun group(title: String?) = Chat(
        id = "group",
        memberIds = listOf("alice", "bob", "cara"),
        isGroup = true,
        title = title,
        createdBy = "bob",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 1L,
    )

    // The default title cases match PhoneAndChatTests.swift, so both apps name groups the same way.
    @Test
    fun defaultTitleListsNames() {
        assertEquals("Kraig, Brenda", ChatIdentity.defaultGroupTitle(listOf("  Kraig  ", "Brenda\n")))
        assertEquals("Kraig, Brenda & Logan", ChatIdentity.defaultGroupTitle(listOf("Kraig", "Brenda", "Logan")))
        assertEquals(
            "Kraig, Brenda, Logan & Mia",
            ChatIdentity.defaultGroupTitle(listOf("Kraig", "Brenda", "Logan", "Mia")),
        )
        assertEquals(
            "Kraig, Brenda, Logan & 3 others",
            ChatIdentity.defaultGroupTitle(listOf("Kraig", "Brenda", "Logan", "Mia", "Noah", "Ava")),
        )
    }

    @Test
    fun defaultTitleCountsMissingNames() {
        assertEquals("Kraig, Logan & 1 other", ChatIdentity.defaultGroupTitle(listOf("Kraig", null, "Logan")))
        assertEquals("Brenda & 1 other", ChatIdentity.defaultGroupTitle(listOf(null, "Brenda")))
        assertEquals("Kraig & 3 others", ChatIdentity.defaultGroupTitle(listOf("Kraig", "", "   ", null)))
        assertEquals("Group chat", ChatIdentity.defaultGroupTitle(listOf(null, "")))
        assertEquals("Group chat", ChatIdentity.defaultGroupTitle(emptyList()))
    }

    @Test
    fun defaultTitleStaysWithinLimit() {
        val long = "A".repeat(40)
        val title = ChatIdentity.defaultGroupTitle(listOf(long + "1", long + "2", long + "3"))
        assertEquals(long + "1 & 2 others", title)
        val huge = "B".repeat(200)
        val shortened = ChatIdentity.defaultGroupTitle(listOf(huge, huge))
        assertEquals(80, shortened.length)
        assertTrue(shortened.endsWith("… & 1 other"))
    }

    @Test
    fun resolvedTitlePrefersEnteredName() {
        assertEquals("Family", ChatIdentity.resolvedGroupTitle("  Family  ", listOf("Kraig")))
        assertEquals("Kraig, Brenda", ChatIdentity.resolvedGroupTitle("   ", listOf("Kraig", "Brenda")))
        assertEquals("Kraig, Brenda", ChatIdentity.resolvedGroupTitle(null, listOf("Kraig", "Brenda")))
        assertEquals(80, ChatIdentity.resolvedGroupTitle("x".repeat(120), emptyList()).length)
        // An emoji that doesn't fit is dropped, not cut in half.
        assertEquals("x".repeat(79), ChatIdentity.resolvedGroupTitle("x".repeat(79) + "😀", emptyList()))
    }

    @Test
    fun defaultTitleListsCreatorFirst() {
        val profiles = mapOf(
            "alice" to PublicProfile("alice", "Alice", "#2E6150", 1L),
            "bob" to PublicProfile("bob", "Bob", "#2E6150", 1L),
        )
        assertEquals(listOf("Bob", "Alice", null), ChatIdentity.memberNamesForDefaultTitle(group(null), profiles))
        assertEquals("Alice, Bob", ChatIdentity.displayTitle(group(null), "cara", profiles))
    }

    @Test
    fun onlyRealEditsCountAsChanged() {
        assertFalse(GroupNameField("Family").isChanged)
        assertFalse(GroupNameField(" Family ", "Family").isChanged)
        assertFalse(GroupNameField(" ", null).isChanged)
        assertTrue(GroupNameField("Cousins", "Family").isChanged)
        assertTrue(GroupNameField("", "Family").isChanged)
    }

    @Test
    fun someoneElsesRenameIsNotAnEdit() {
        val followed = GroupNameField("Family").followingTitle("Cousins")
        assertEquals("Cousins", followed.text)
        assertFalse(followed.isChanged)

        val typed = GroupNameField("Fam", "Family").followingTitle("Cousins")
        assertEquals("Fam", typed.text)
        assertTrue(typed.isChanged)
        assertEquals("", GroupNameField("", "Family").followingTitle("Cousins").text)
    }

    @Test
    fun failedSaveStaysOnScreenAndNamesTheLostChange() {
        val saving = GroupNameField("Cousins", "Family", isSaving = true)
        // Firestore shows our own write before the server rejects it.
        assertEquals(saving, saving.followingTitle("Cousins"))
        val state = ThreadState(chat = group("Cousins"), info = ChatInfoState(saving))
            .withFailedNameSave(saving, "Cousins")
        assertEquals("Couldn't save the group name \"Cousins\". Please try again.", state.info?.error)
        assertNull(state.error)
        assertEquals(GroupNameField("Family"), state.info?.name)
        // A rename by someone else that arrived meanwhile is shown, not undone.
        val renamed = ThreadState(chat = group("Clan"), info = ChatInfoState(saving))
            .withFailedNameSave(saving, "Cousins")
        assertEquals(GroupNameField("Clan"), renamed.info?.name)
    }

    @Test
    fun failedClearNamesTheOldName() {
        val saving = GroupNameField("", "Family", isSaving = true)
        assertEquals("Couldn't remove the group name \"Family\". Please try again.", saving.saveErrorText)
    }

    @Test
    fun errorsAfterClosingShowInTheChat() {
        val saving = GroupNameField("Cousins", "Family", isSaving = true)
        val closed = ThreadState(chat = group("Family"), info = ChatInfoState(saving)).closingInfoAfterSave(saving)
        assertNull(closed.info)
        assertEquals(saving.saveErrorText, closed.withFailedNameSave(saving, "Cousins").error)

        // An old save finishing doesn't close or change a screen that was opened again.
        val reopened = closed.copy(info = ChatInfoState(GroupNameField("Family")))
        assertEquals(reopened, reopened.closingInfoAfterSave(saving))
        assertEquals("Oops", reopened.withInfoError("Oops").info?.error)
    }
}
