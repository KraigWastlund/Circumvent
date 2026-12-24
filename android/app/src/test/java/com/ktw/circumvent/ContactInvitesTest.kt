package com.ktw.circumvent

import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.util.ContactInvites
import com.ktw.circumvent.util.ContactPick
import com.ktw.circumvent.util.Invitee
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.IOException

class ContactInvitesTest {
    private val own = "+18015550100"
    private val people = listOf(
        PhoneLookup("+18015550101", "sam", "Sam"),
        PhoneLookup("+18015550102", "alex", "Alex"),
        PhoneLookup("+18015550103", "bob", "Bob"),
    )
    private val samPick = ContactPick("Sam S", listOf("(801) 555-0101"))
    private val alexPick = ContactPick("Alex A", listOf("(801) 555-0102"))
    private val bobPick = ContactPick("Bob B", listOf("(801) 555-0103"))
    private val patPick = ContactPick("Pat P", listOf("(801) 555-0199"))
    private val asked = mutableListOf<String>()

    private fun group(vararg memberIds: String) = Chat(
        id = "g1",
        memberIds = memberIds.toList(),
        isGroup = true,
        createdBy = "me",
        createdAtEpochMs = 1L,
        updatedAtEpochMs = 1L,
    )

    private suspend fun ContactInvites.pick(
        vararg picks: ContactPick,
        chat: Chat = group("me"),
        invites: List<GroupInvite> = emptyList(),
        invite: suspend (String) -> Unit = { asked += it },
    ) = working().inviting(
        picks.toList(), own, chat, invites,
        lookup = { number -> people.find { it.e164 == number } },
        invite = invite,
        errorText = { "Try again." },
    )

    @Test
    fun someoneOnYakYakIsInvitedAndSomeoneElseCanBeSentAMessage() = runTest {
        val result = ContactInvites().pick(samPick, patPick)
        assertEquals(listOf("sam"), asked)
        assertEquals(
            ContactInvites(invitees = listOf(Invitee("Pat P", "+18015550199")), status = "Invited Sam."),
            result,
        )
    }

    @Test
    fun membersAndInvitedPeopleAreNotInvitedAgain() = runTest {
        val result = ContactInvites()
            .pick(samPick, alexPick, bobPick, chat = group("me", "sam", "bob"), invites = listOf(GroupInvite("g1", "alex")))
        assertEquals(emptyList<String>(), asked)
        assertEquals("Sam and Bob are already in this group.\nAlex is already invited.", result.status)
        assertNull(result.error)
    }

    @Test
    fun openInvitesCountTowardTheLimit() = runTest {
        val members = Array(13) { "member$it" }
        // The second invite's person already joined, so they count once.
        val invites = listOf(GroupInvite("g1", "cara"), GroupInvite("g1", "member1"), GroupInvite("g1", "dan"))
        val result = ContactInvites().pick(samPick, alexPick, chat = group(*members), invites = invites)
        assertEquals(listOf("sam"), asked)
        assertEquals("Invited Sam.", result.status)
        assertEquals(
            "No room to invite Alex. A group can have up to 16 people, counting open invites.",
            result.error,
        )
    }

    @Test
    fun oneRefusalDoesNotStopTheOthers() = runTest {
        val result = ContactInvites().pick(samPick, alexPick) { if (it == "sam") throw IOException() }
        assertEquals("Invited Alex.", result.status)
        assertEquals("Couldn't invite Sam. Try again.", result.error)
        assertFalse(result.isWorking)
    }

    @Test
    fun aContactWithoutANameDoesNotShowTheirNumber() = runTest {
        val result = ContactInvites()
            .pick(ContactPick("(801) 555-0199", listOf("8015550199")), ContactPick("555-0101", listOf("555-0101")))
        assertEquals(listOf(Invitee(ContactInvites.NAMELESS, "+18015550199")), result.invitees)
        assertEquals(
            "No usable phone number for a contact without a name. Type it in with the area code.",
            result.error,
        )
    }

    @Test
    fun yourOwnCardIsExplained() = runTest {
        assertEquals("That's your own number.", ContactInvites().pick(ContactPick("Me", listOf(own))).status)
    }

    @Test
    fun earlierPeopleStayUntilTheyJoinOrAreRemoved() = runTest {
        val before = ContactInvites(
            invitees = listOf(Invitee("Pat P", "+18015550199"), Invitee("Sam S", "+18015550101")),
        )
        val after = before.pick(samPick)
        assertEquals(listOf("sam"), asked)
        assertEquals(listOf(Invitee("Pat P", "+18015550199")), after.invitees)
        assertEquals(emptyList<Invitee>(), after.removingInvitee("+18015550199").invitees)
    }
}
