package com.ktw.circumvent

import com.ktw.circumvent.data.CannotStartChatException
import com.ktw.circumvent.data.openOrCreate
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class OpenOrCreateTest {
    private class Refused : Exception("PERMISSION_DENIED: Missing or insufficient permissions.")

    /** Like the rules: reading a chat that doesn't exist is refused. */
    private class Server(var chat: String? = null, val createError: Exception? = null) {
        var creates = 0
        var readError: Exception? = null

        suspend fun open(): String? = openOrCreate(
            isRefused = { it is Refused },
            read = {
                readError?.let { throw it }
                chat ?: throw Refused()
            },
            create = {
                creates++
                createError?.let { throw it }
                chat = "new"
            },
        )
    }

    private suspend fun failureOf(server: Server): Throwable? = runCatching { server.open() }.exceptionOrNull()

    @Test
    fun createsAChatWhenReadingItIsRefused() = runTest {
        val server = Server()
        assertEquals("new", server.open())
        assertEquals(1, server.creates)
    }

    @Test
    fun opensAnExistingChatWithoutCreating() = runTest {
        val server = Server(chat = "existing")
        assertEquals("existing", server.open())
        assertEquals(0, server.creates)
    }

    @Test
    fun aRefusedCreateShowsAPlainMessage() = runTest {
        val error = failureOf(Server(createError = Refused()))
        assertTrue(error is CannotStartChatException)
        assertEquals("You can't start this chat right now.", error?.message)
    }

    @Test
    fun otherErrorsArePassedOn() = runTest {
        val offline = Exception("offline")
        assertSame(offline, failureOf(Server(createError = offline)))

        val unreadable = Server().apply { readError = offline }
        assertSame(offline, failureOf(unreadable))
        assertEquals(0, unreadable.creates)
    }

    @Test
    fun opensTheChatTheOtherPersonJustCreated() = runTest {
        var chat: String? = null
        val opened = openOrCreate(
            isRefused = { it is Refused },
            read = { chat ?: throw Refused() },
            create = {
                chat = "theirs"
                throw Refused()
            },
        )
        assertEquals("theirs", opened)
    }

    @Test
    fun aCreatedChatThatCannotBeReadBackIsNotAnError() = runTest {
        var created = false
        val opened = openOrCreate<String>(
            isRefused = { it is Refused },
            read = { throw if (created) Exception("offline") else Refused() },
            create = { created = true },
        )
        assertNull(opened)
        assertTrue(created)
    }
}
