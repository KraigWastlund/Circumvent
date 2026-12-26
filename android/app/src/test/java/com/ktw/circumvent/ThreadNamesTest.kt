package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.util.AccountDeletion
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.ThreadNames
import com.ktw.circumvent.util.ThreadNames.Resolved
import com.ktw.circumvent.util.ThreadNames.Source
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ThreadNamesTest {
    private val bob = PublicProfile("bob", "Bob Smith", "#2E6150", 1L)
    private val bobby = bob.copy(chatDisplayName = "Bobby")

    private fun chat(names: Map<String, String> = emptyMap()) = Chat(
        id = "alice_bob",
        memberIds = listOf("alice", "bob"),
        createdBy = "alice",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 1L,
        memberDisplayNames = names,
    )

    @Test
    fun theNameForTheChatWinsThenTheDisplayNameThenTheName() {
        val grandpa = chat(mapOf("bob" to " Grandpa "))
        assertEquals(Resolved("Grandpa", Source.CHAT), ThreadNames.resolve(grandpa, bobby))
        assertEquals(Resolved("Bobby", Source.PROFILE), ThreadNames.resolve(chat(), bobby))
        assertEquals(Resolved("Bob Smith", Source.NAME), ThreadNames.resolve(chat(), bob))
        assertEquals(Resolved("Bobby", Source.PROFILE), ThreadNames.resolve(null, bobby))
        assertEquals(Resolved("Bobby", Source.PROFILE), ThreadNames.withoutChat(bobby))
    }

    @Test
    fun blankNamesAndOtherPeoplesNamesDontCount() {
        val names = chat(mapOf("bob" to "  ", "alice" to "Ali"))
        assertEquals("Bobby", ThreadNames.resolve(names, bobby).name)
        assertEquals("Bob Smith", ThreadNames.resolve(names, bob.copy(chatDisplayName = " ")).name)
    }

    @Test
    fun aDeletedAccountLosesItsNameInTheChat() {
        val gone = AccountDeletion.deletedProfile("bob")
        assertEquals(AccountDeletion.DELETED_NAME, ThreadNames.resolve(chat(mapOf("bob" to "Grandpa")), gone).name)
    }

    @Test
    fun aChatShowsTheNamesInItAndOtherScreensTheProfile() {
        val session = SessionState(uid = "alice", publicProfiles = mapOf("bob" to bobby))
        val grandpa = chat(mapOf("bob" to "Grandpa"))
        assertEquals("Grandpa", session.profileIn(grandpa, "bob")?.displayName)
        assertEquals("Bobby", session.profileIn(chat(), "bob")?.displayName)
        assertEquals("Bob Smith", session.profileFor("bob")?.displayName)
        assertNull(session.profileIn(grandpa, "cara"))
        assertEquals("Grandpa", ChatIdentity.displayTitle(grandpa, "alice", session.publicProfiles))
    }

    @Test
    fun bothFieldsAreReadFromFirestore() {
        val read = FirestoreMapper.chat(
            "alice_bob",
            mapOf(
                "memberIds" to listOf("alice", "bob"),
                "createdBy" to "alice",
                "createdAt" to 1L,
                "updatedAt" to 1L,
                "memberDisplayNames" to mapOf("bob" to "Grandpa", "alice" to 7),
            ),
        )
        assertEquals(mapOf("bob" to "Grandpa"), read?.memberDisplayNames)

        val card = mapOf("displayName" to "Bob", "updatedAt" to 1L)
        assertEquals("Bobby", FirestoreMapper.publicProfile("bob", card + ("chatDisplayName" to "Bobby"))?.chatDisplayName)
        assertNull(FirestoreMapper.publicProfile("bob", card)?.chatDisplayName)
        val user = card + mapOf("phoneNumber" to "+15550100100", "createdAt" to 1L, "chatDisplayName" to "Bobby")
        assertEquals("Bobby", FirestoreMapper.userProfile("bob", user)?.chatDisplayName)
    }

    @Test
    fun blankIsValidBecauseItRemovesTheName() {
        assertTrue(ThreadNames.isValid(" "))
        assertTrue(ThreadNames.isValid(" " + "x".repeat(40)))
        assertEquals(false, ThreadNames.isValid("x".repeat(41)))
    }
}
