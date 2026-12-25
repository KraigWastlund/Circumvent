package com.ktw.circumvent

import com.ktw.circumvent.data.Listening
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.documentReading
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.data.listReading
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.ui.ChatListStatus
import com.ktw.circumvent.ui.SessionState
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ListeningTest {
    private val values = mutableListOf<String>()
    private val problems = mutableListOf<String?>()

    private fun TestScope.listen(readings: Flow<Reading<String>>) {
        backgroundScope.launch { readings.keepListening { problems += it }.collect { values += it } }
    }

    private fun server(value: String) = Reading.Value(value, fromCache = false)
    private fun cached(value: String) = Reading.Value(value, fromCache = true)

    @Test
    fun anErrorKeepsTheValueAndTheListenerComesBack() = runTest {
        var attached = 0
        listen(
            flow {
                attached++
                if (attached == 1) {
                    emit(server("chats"))
                    throw IllegalStateException("Denied")
                }
                emit(server("newer chats"))
                awaitCancellation()
            },
        )
        runCurrent()
        assertEquals(listOf("chats"), values)
        assertEquals(listOf(null, "Denied"), problems)

        advanceTimeBy(2_001)
        assertEquals(2, attached)
        assertEquals(listOf("chats", "newer chats"), values)
        assertEquals(listOf(null, "Denied", null), problems)
    }

    @Test
    fun retriesSlowDownUntilTheServerAnswers() = runTest {
        val attachedAt = mutableListOf<Long>()
        listen(
            flow {
                attachedAt += currentTime
                // The phone's own copy doesn't mean the connection works again.
                emit(cached("chats"))
                if (attachedAt.size == 4) emit(server("chats"))
                throw IllegalStateException("Denied")
            },
        )
        advanceTimeBy(16_500)
        assertEquals(listOf(0L, 2_000L, 6_000L, 14_000L, 16_000L), attachedAt)
        assertEquals(listOf("chats"), values)
        assertEquals(listOf("Denied", "Denied", "Denied", null, "Denied", "Denied"), problems)
        assertEquals(30_000L, Listening.retryDelayMs(100))
    }

    @Test
    fun unresolvedIsAProblemOnlyIfTheServerStaysSilent() = runTest {
        listen(
            flow {
                emit(Reading.Unresolved)
                delay(10_000)
                emit(server("chats"))
                // The connection goes away later: what was read still holds.
                emit(Reading.Unresolved)
                awaitCancellation()
            },
        )
        advanceTimeBy(2_900)
        assertEquals(emptyList<String?>(), problems)
        advanceTimeBy(200)
        assertEquals(listOf<String?>(Listening.OFFLINE_MESSAGE), problems)
        advanceTimeBy(20_000)
        assertEquals(listOf(Listening.OFFLINE_MESSAGE, null), problems)
        assertEquals(listOf("chats"), values)
    }

    @Test
    fun aQuickAnswerIsNoProblem() = runTest {
        listen(
            flow {
                emit(Reading.Unresolved)
                delay(1_000)
                emit(server("chats"))
                awaitCancellation()
            },
        )
        advanceTimeBy(20_000)
        assertEquals(listOf<String?>(null), problems)
    }

    @Test
    fun onlyTheServerCanSayThereIsNothing() {
        assertEquals(Reading.Unresolved, documentReading<String>(null, exists = false, fromCache = true))
        // There, but it couldn't be read.
        assertEquals(Reading.Unresolved, documentReading<String>(null, exists = true, fromCache = false))
        assertEquals(Reading.Value(null, false), documentReading<String>(null, exists = false, fromCache = false))
        assertEquals(cached("me"), documentReading("me", exists = true, fromCache = true))

        assertEquals(Reading.Unresolved, listReading(emptyList<String>(), fromCache = true))
        assertEquals(Reading.Value(emptyList<String>(), false), listReading(emptyList<String>(), fromCache = false))
        assertEquals(Reading.Value(listOf("a"), true), listReading(listOf("a"), fromCache = true))
    }

    @Test
    fun chatListStatus() {
        val session = SessionState(uid = "alice")
        val chat = Chat("c", listOf("alice", "bob"), createdBy = "alice", createdAtEpochMs = 1, updatedAtEpochMs = 1)
        assertEquals(ChatListStatus.LOADING, session.chatListStatus)
        assertEquals(ChatListStatus.FAILED, session.copy(chatsError = "Denied").chatListStatus)
        assertEquals(ChatListStatus.FAILED, session.copy(chatsLoaded = true, chatsError = "Denied").chatListStatus)
        assertEquals(ChatListStatus.EMPTY, session.copy(chatsLoaded = true).chatListStatus)
        assertEquals(ChatListStatus.LIST, session.copy(chats = listOf(chat), chatsError = "Denied").chatListStatus)
    }

    @Test
    fun aProfileThatCannotBeReadDoesNotOpenProfileSetup() {
        val session = SessionState(uid = "alice", profileError = "Denied")
        assertFalse(session.needsProfileSetup)
        assertTrue(session.copy(profileLoaded = true, profileError = null).needsProfileSetup)
    }
}
