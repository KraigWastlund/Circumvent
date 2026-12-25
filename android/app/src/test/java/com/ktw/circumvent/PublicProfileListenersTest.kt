package com.ktw.circumvent

import com.ktw.circumvent.data.PublicProfileListeners
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.util.AccountDeletion
import com.ktw.circumvent.util.ChatIdentity
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PublicProfileListenersTest {
    private val server = mutableMapOf<String, MutableStateFlow<Reading<PublicProfile?>>>()
    private val attached = mutableListOf<String>()
    private val detached = mutableListOf<String>()
    private val shown = mutableMapOf<String, PublicProfile>()

    private fun card(uid: String, name: String, color: String = "#2E6150") = PublicProfile(uid, name, color, 1L)

    private fun set(uid: String, profile: PublicProfile?) {
        val reading = Reading.Value(profile, fromCache = false)
        server.getOrPut(uid) { MutableStateFlow(reading) }.value = reading
    }

    private fun TestScope.listeners() = PublicProfileListeners(
        scope = backgroundScope,
        observe = { uid ->
            server.getValue(uid).onStart { attached += uid }.onCompletion { detached += uid }
        },
        onChange = { uid, profile -> shown[uid] = profile },
    )

    @Test
    fun changesShowWithoutLoadingAgain() = runTest {
        set("bob", card("bob", "Bob"))
        val listeners = listeners()
        listeners.follow(setOf("bob"))
        runCurrent()
        assertEquals("Bob", shown["bob"]?.displayName)

        val changed = card("bob", "Bobby", "#C45C26").copy(photoURL = "https://example.com/new.jpg")
        set("bob", changed)
        runCurrent()
        assertEquals(changed, shown["bob"])
    }

    @Test
    fun eachPersonHasOneListenerAndKeepsItAfterLeaving() = runTest {
        set("bob", card("bob", "Bob"))
        set("cam", card("cam", "Cam"))
        val listeners = listeners()
        listeners.follow(setOf("bob", "cam", ""))
        listeners.follow(setOf("bob"))
        runCurrent()
        assertEquals(listOf("bob", "cam"), attached)
        assertEquals(emptyList<String>(), detached)

        set("cam", card("cam", "Cameron"))
        runCurrent()
        assertEquals("Cameron", shown["cam"]?.displayName)
    }

    @Test
    fun aProfileTheServerSaysIsGoneShowsAsADeletedAccount() = runTest {
        set("bob", card("bob", "Bob"))
        listeners().follow(setOf("bob"))
        runCurrent()
        // Only missing from this phone's copy.
        server.getValue("bob").value = Reading.Unresolved
        runCurrent()
        assertEquals("Bob", shown["bob"]?.displayName)

        set("bob", null)
        runCurrent()
        assertEquals(AccountDeletion.deletedProfile("bob"), shown["bob"])
    }

    @Test
    fun aFailedLoadIsTriedAgain() = runTest {
        set("bob", card("bob", "Bob"))
        var tries = 0
        val listeners = PublicProfileListeners(
            scope = backgroundScope,
            observe = { uid ->
                flow {
                    if (++tries == 1) throw IllegalStateException("Unavailable")
                    emitAll(server.getValue(uid))
                }
            },
            onChange = { uid, profile -> shown[uid] = profile },
        )
        listeners.follow(setOf("bob"))
        runCurrent()
        assertEquals(null, shown["bob"])
        advanceTimeBy(2_001)
        assertEquals("Bob", shown["bob"]?.displayName)
    }

    @Test
    fun stoppingEndsEveryListenerAndTheNextSignInStartsAnew() = runTest {
        set("bob", card("bob", "Bob"))
        set("cam", card("cam", "Cam"))
        val listeners = listeners()
        listeners.follow(setOf("bob", "cam"))
        runCurrent()
        listeners.stop()
        shown.clear()
        set("bob", card("bob", "Bobby"))
        runCurrent()
        assertEquals(setOf("bob", "cam"), detached.toSet())
        assertEquals(emptyMap<String, PublicProfile>(), shown)

        listeners.follow(setOf("bob"))
        runCurrent()
        assertEquals("Bobby", shown["bob"]?.displayName)
    }

    @Test
    fun peopleWhoLeftAreStillPartOfTheirMessages() {
        val chat = Chat("c", listOf("alice", "bob"), createdBy = "alice", createdAtEpochMs = 1, updatedAtEpochMs = 1)
        val message = Message(
            id = "m",
            chatId = "c",
            senderId = "cam",
            type = MessageType.TEXT,
            text = "Hi",
            createdAtEpochMs = 1,
            tapbacks = mapOf("dan" to Tapback.quickPicks.first()),
        )
        assertEquals(setOf("alice", "bob", "cam", "dan"), ChatIdentity.people(chat, listOf(message)))
        assertEquals(setOf("cam", "dan"), ChatIdentity.people(null, listOf(message)))
    }
}
