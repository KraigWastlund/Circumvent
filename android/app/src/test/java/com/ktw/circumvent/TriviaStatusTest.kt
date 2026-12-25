package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.triviaReady
import com.ktw.circumvent.model.TriviaStatus
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class TriviaStatusTest {
    private fun isReady(vararg fields: Pair<String, Any?>) = FirestoreMapper.triviaStatus(mapOf(*fields)).isReady

    @Test
    fun everyDifficultyNeedsEnoughForAGame() {
        // Firestore gives whole numbers as Long.
        assertTrue(isReady("easy" to 10L, "medium" to 10L, "hard" to 10L))
        assertTrue(isReady("easy" to 60L, "medium" to 80L, "hard" to 60L))
        assertFalse(isReady("easy" to 9L, "medium" to 80L, "hard" to 60L))
        assertFalse(isReady("easy" to 60L, "medium" to 9L, "hard" to 60L))
        assertFalse(isReady("easy" to 60L, "medium" to 80L, "hard" to 9L))
    }

    @Test
    fun missingOrWrongCountsAreNoQuestions() {
        assertFalse(isReady())
        assertFalse(isReady("easy" to 10L, "medium" to 10L))
        assertFalse(isReady("easy" to 10L, "medium" to 10L, "hard" to "10"))
        assertFalse(isReady("easy" to 10L, "medium" to 10L, "hard" to null))
    }

    @Test
    fun followsTheServer() = runTest {
        val loaded = TriviaStatus(10, 10, 10)
        val server = MutableSharedFlow<Reading<TriviaStatus?>>()
        val seen = mutableListOf<Boolean>()
        backgroundScope.launch { triviaReady(server).toList(seen) }
        runCurrent()
        assertEquals(listOf(false), seen)

        // Nothing loaded yet, then questions are published, then taken away again.
        for (status in listOf(null, loaded, null)) {
            server.emit(Reading.Value(status, fromCache = false))
            runCurrent()
        }
        assertEquals(listOf(false, true, false), seen)
    }

    @Test
    fun comesBackAfterAnError() = runTest {
        // Such as before the rules that allow reading it are deployed.
        var attempts = 0
        val readings = flow<Reading<TriviaStatus?>> {
            attempts++
            check(attempts > 1) { "PERMISSION_DENIED" }
            emit(Reading.Value(TriviaStatus(10, 10, 10), fromCache = false))
        }
        val seen = mutableListOf<Boolean>()
        backgroundScope.launch { triviaReady(readings).toList(seen) }
        runCurrent()
        assertEquals(listOf(false), seen)
        advanceTimeBy(2_001)
        assertEquals(listOf(false, true), seen)
    }
}
