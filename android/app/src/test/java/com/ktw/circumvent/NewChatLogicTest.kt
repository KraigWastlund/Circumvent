package com.ktw.circumvent

import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.util.ContactPick
import com.ktw.circumvent.util.ContactRow
import com.ktw.circumvent.util.InviteMessage
import com.ktw.circumvent.util.Invitee
import com.ktw.circumvent.util.NewChatPeople
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class NewChatLogicTest {
    private val sam = PhoneLookup(e164 = "+18015550101", uid = "sam", displayName = "Sam")
    private val alex = PhoneLookup(e164 = "+18015550102", uid = "alex", displayName = "Alex")
    private val directory: suspend (String) -> PhoneLookup? = { e164 -> listOf(sam, alex).find { it.e164 == e164 } }

    @Test
    fun severalContactsAreAddedAtOnceAndOthersBecomeInvites() = runTest {
        val added = NewChatPeople().addingPicks(
            listOf(
                ContactPick("Sam S", listOf("(801) 555-0101")),
                ContactPick("Pat P", listOf("801-555-0199", "801-555-0198")),
                ContactPick("Alex A", listOf("+1 801 555 0102")),
            ),
            ownPhone = "+18015550100",
            lookup = directory,
        )
        assertNull(added.error)
        assertEquals(listOf(sam, alex), added.people.recipients)
        assertEquals(listOf(Invitee("Pat P", "+18015550199")), added.people.invitees)
    }

    @Test
    fun anyOfAContactsNumbersCanMatch() = runTest {
        val added = NewChatPeople()
            .addingPicks(listOf(ContactPick("Sam S", listOf("8015550177", "8015550101"))), null, directory)
        assertEquals(NewChatPeople(recipients = listOf(sam)), added.people)
    }

    @Test
    fun ownNumberIsSkippedAndUnusableNumbersAreReported() = runTest {
        val added = NewChatPeople().addingPicks(
            listOf(ContactPick("Me", listOf("8015550101")), ContactPick("Shorty", listOf("555-0101"))),
            ownPhone = "+18015550101",
            lookup = directory,
        )
        assertEquals(NewChatPeople(), added.people)
        assertEquals("No usable phone number for Shorty. Type it in with the area code.", added.error)
    }

    @Test
    fun aFailedLookupIsNotAnInviteAndKeepsTheOthers() = runTest {
        val added = NewChatPeople().addingPicks(
            listOf(ContactPick("Pat P", listOf("8015550199")), ContactPick("Sam S", listOf("8015550101"))),
            ownPhone = null,
        ) { number -> if (number == "+18015550199") throw IOException() else directory(number) }
        assertEquals(NewChatPeople(recipients = listOf(sam)), added.people)
        assertEquals("Couldn't check Pat P. Check your connection and try again.", added.error)
    }

    @Test
    fun addingAgainDoesNotDuplicateAndJoiningClearsTheInvite() {
        val invited = NewChatPeople().adding(Invitee(null, sam.e164)).adding(Invitee("Sam S", sam.e164))
        assertEquals(listOf("(801) 555-0101"), invited.invitees.map { it.label })
        assertEquals(NewChatPeople(recipients = listOf(sam)), invited.adding(sam).adding(sam))
    }

    @Test
    fun startWorksWithANumberStillInTheBox() = runTest {
        assertFalse(NewChatPeople().canStart(""))
        assertFalse(NewChatPeople().canStart("(801) 555"))
        assertTrue(NewChatPeople().canStart("(801) 555-0101"))
        assertTrue(NewChatPeople(recipients = listOf(sam)).canStart(""))

        val added = NewChatPeople(recipients = listOf(alex)).addingTyped("(801) 555-0101", null, directory)
        assertTrue(added.inChat)
        assertTrue(added.clearsInput)
        assertEquals(listOf(alex, sam), added.people.recipients)
    }

    @Test
    fun aTypedNumberNotOnYakYakBecomesAnInviteAndStopsStart() = runTest {
        val added = NewChatPeople().addingTyped("8015550199", null, directory)
        assertFalse(added.inChat)
        assertTrue(added.clearsInput)
        assertNull(added.error)
        assertEquals(NewChatPeople(invitees = listOf(Invitee(null, "+18015550199"))), added.people)
    }

    @Test
    fun aTypedNumberThatCantBeUsedStaysInTheBoxWithAReason() = runTest {
        val people = NewChatPeople()
        val invalid = people.addingTyped("555", null, directory)
        val own = people.addingTyped("8015550101", "+18015550101", directory)
        val offline = people.addingTyped("8015550101", null) { throw IOException() }
        assertEquals("Enter a valid phone number.", invalid.error)
        assertEquals("That's your own number.", own.error)
        assertEquals("Couldn't check that number. Check your connection and try again.", offline.error)
        for (added in listOf(invalid, own, offline)) {
            assertFalse(added.inChat)
            assertFalse(added.clearsInput)
            assertEquals(people, added.people)
        }
    }

    @Test
    fun aChatHoldsSixteenPeopleCountingYou() {
        val others = (1..16).map { PhoneLookup("+1801555%04d".format(it), "uid$it", "Person $it") }
        assertNull(NewChatPeople(recipients = others.take(15)).sizeError)
        assertNotNull(NewChatPeople(recipients = others).sizeError)
    }

    @Test
    fun pickedNumbersAreGroupedByPersonWithMobileFirst() {
        val picks = ContactPick.fromRows(
            listOf(
                ContactRow("a", "Sam Smith", "8015550111", isMobile = false),
                ContactRow("b", " ", "8015550122", isMobile = false),
                ContactRow("a", "Sam Smith", "8015550101", isMobile = true),
            ),
        )
        assertEquals(
            listOf(
                ContactPick("Sam Smith", listOf("8015550101", "8015550111")),
                ContactPick("8015550122", listOf("8015550122")),
            ),
            picks,
        )
    }

    @Test
    fun inviteTextHasNoLinkYet() {
        assertFalse(InviteMessage.TEXT.contains("http"))
        assertTrue(InviteMessage.TEXT.endsWith("Reply and I'll help you get it."))
    }
}
