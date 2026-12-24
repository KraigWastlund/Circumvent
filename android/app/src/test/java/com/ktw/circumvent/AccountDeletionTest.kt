package com.ktw.circumvent

import com.ktw.circumvent.data.ServerErrors
import com.ktw.circumvent.data.keepAsking
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.ui.SessionState
import com.ktw.circumvent.util.AccountDeletion
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.ChatListRowLogic
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class AccountDeletionTest {
    private val gone = AccountDeletion.deletedProfile("gone")
    private val me = UserProfile("me", "+18015550123", "Me", "#2E6150", createdAtEpochMs = 1, updatedAtEpochMs = 1)
    private val signedIn = SessionState(uid = "me", profile = me, profileLoaded = true)

    private fun chat(isGroup: Boolean) = Chat(
        id = "c",
        memberIds = if (isGroup) listOf("me", "ann") else listOf("gone", "me"),
        isGroup = isGroup,
        title = if (isGroup) "Family" else null,
        createdBy = "gone",
        createdAtEpochMs = 1,
        updatedAtEpochMs = 1,
        lastMessageText = "Hi",
        lastMessageSenderId = "gone",
    )

    @Test
    fun aDirectChatWithADeletedPersonHasATitle() {
        assertEquals("Deleted account", ChatIdentity.displayTitle(chat(isGroup = false), "me", mapOf("gone" to gone)))
    }

    @Test
    fun aGroupPreviewUsesTheWholeLabel() {
        val label = ChatListRowLogic.senderLabel(chat(isGroup = true), "me") { uid ->
            gone.displayName.takeIf { uid == "gone" }
        }
        assertEquals("Deleted account", label)
    }

    @Test
    fun theWarningSaysWhatStaysAndThatItIsPermanent() {
        assertTrue(AccountDeletion.WARNING.contains("Messages and photos you already sent stay"))
        assertTrue(AccountDeletion.WARNING.contains("can't be undone"))
    }

    @Test
    fun aMissingProfileOpensSetupOnlyForANewAccount() {
        val unexplained = signedIn.withMissingProfile()
        assertFalse(unexplained.profileLoaded)
        assertFalse(unexplained.needsProfileSetup)

        val new = unexplained.withMissingProfileExplained(deleted = false)
        assertTrue(new.needsProfileSetup)
        assertEquals(AccountDeletion.Idle, new.accountDeletion)

        val deleted = unexplained.withMissingProfileExplained(deleted = true)
        assertEquals(AccountDeletion.Unfinished, deleted.accountDeletion)
        assertFalse(deleted.canCancelAccountDeletion)
    }

    @Test
    fun aDeletionUnderWayOrFailedIsNotReplaced() {
        for (deletion in listOf(AccountDeletion.Deleting, AccountDeletion.Failed("Try again."))) {
            val session = signedIn.copy(accountDeletion = deletion).withMissingProfile()
            assertEquals(deletion, session.withMissingProfileExplained(deleted = true).accountDeletion)
        }
    }

    @Test
    fun onlyAFailureThatLeftTheProfileCanBeCalledOff() {
        val failed = signedIn.copy(accountDeletion = AccountDeletion.Failed("Try again."))
        assertTrue(failed.canCancelAccountDeletion)
        assertFalse(failed.withMissingProfile().canCancelAccountDeletion)
        assertFalse(signedIn.copy(accountDeletion = AccountDeletion.Deleting).canCancelAccountDeletion)
    }

    @Test
    fun failuresAreExplained() {
        val unconfirmed = "Couldn't confirm that your account was deleted. Check your connection and try again."
        assertEquals(unconfirmed, ServerErrors.deletionText("UNAVAILABLE"))
        assertEquals(unconfirmed, ServerErrors.deletionText("DEADLINE_EXCEEDED"))
        assertEquals(unconfirmed, ServerErrors.deletionText(IllegalStateException("INTERNAL", IOException())))
        assertEquals("Your account wasn't completely deleted. Try again.", ServerErrors.deletionText("INTERNAL"))
        assertTrue(ServerErrors.deletionText("UNAUTHENTICATED").startsWith("Your sign-in has expired."))
        assertTrue(ServerErrors.deletionText("NOT_FOUND").contains("isn't available right now"))
    }

    /** Firebase's own exception for a missing sign-in can't be made in a unit test. */
    @Test
    fun otherErrorsDoNotMeanTheAccountIsGone() {
        assertFalse(ServerErrors.isAccountGone(IOException()))
        assertFalse(ServerErrors.isAccountGone(IllegalStateException("INTERNAL", IOException())))
    }

    @Test
    fun askingGoesOnUntilTheServerAnswers() = runTest {
        val problems = mutableListOf<String>()
        var tries = 0
        val answer = keepAsking({ problems += it }) {
            if (++tries < 3) throw IOException("Offline")
            "deleted"
        }
        assertEquals("deleted", answer)
        assertEquals(listOf("Offline", "Offline"), problems)
        assertEquals(6_000L, currentTime)
    }
}
