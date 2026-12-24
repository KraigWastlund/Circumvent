package com.ktw.circumvent

import com.ktw.circumvent.data.ChatKeyStore
import com.ktw.circumvent.data.ChatKeyring
import com.ktw.circumvent.data.ChatKeys
import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.readWith
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.util.MessageCipher
import com.ktw.circumvent.util.MessageEditing
import java.io.IOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class MessageCipherTest {
    /**
     * The key of "chat-1", and text encrypted by the server. The same values are in
     * `functions/test/messageCrypto.test.ts` and MessageCipherTests.swift.
     */
    private val keyText = "db5ADIksZ6H1f+TX4vm4GbZ1gbdyDK9Lt1iv0ulGlK4="
    private val fromServer = "yy1:Vgw4P1xpgUBrvfCpumV/XRghffnT9wM6WP8fcPNWzrAV4NyDpz4jkQGMF78z"
    private val key = MessageCipher.key(keyText)!!

    // Cipher

    @Test
    fun readsWhatTheServerEncrypted() {
        assertEquals("Dinner at 6? 🍕", MessageCipher.open(fromServer, key))
    }

    @Test
    fun readsBackWhatItWrote() {
        // "Hi" alone would now and then turn up in the random base64 by chance; "!" never does.
        for (text in listOf("Hi!", "Grüße 👨‍👩‍👧 مرحبا", "a".repeat(4000))) {
            val sealed = MessageCipher.seal(text, key)
            assertTrue(MessageCipher.isSealed(sealed))
            assertFalse(text in sealed)
            assertEquals(text, MessageCipher.open(sealed, key))
        }
        val sealed = MessageCipher.seal("Hi", key)
        assertNotEquals(sealed, MessageCipher.seal("Hi", key))
        // Nonce, two letters and tag: the layout the iPhone and the server read.
        assertEquals("yy1:".length + 40, sealed.length)
        assertNull(MessageCipher.open(sealed, MessageCipher.key("A".repeat(43) + "=")!!))
    }

    @Test
    fun typedTextIsNotEncryptedText() {
        for (text in listOf("", "Hello", "yy1:", "yy1:hello", "yy1:aGk=", fromServer.dropLast(1), "$fromServer ")) {
            assertFalse(text, MessageCipher.isSealed(text))
        }
        assertNull(MessageCipher.key("aGk="))
    }

    @Test
    fun longestTextFitsTheServerLimits() {
        // The limits of isSealedText in firestore.rules.
        assertTrue(MessageCipher.seal("\u4E2D".repeat(MessageEditing.MAX_LENGTH), key).length <= 22_000)
        val pizzas = MessageCipher.preview("🍕".repeat(300))
        assertEquals("🍕".repeat(280), pizzas)
        assertTrue(MessageCipher.seal(pizzas, key).length <= 1600)
        // An accent isn't separated from its letter.
        assertEquals("a".repeat(279), MessageCipher.preview("a".repeat(279) + "e\u0301" + "b"))
        assertEquals("Hi", MessageCipher.preview("Hi"))
    }

    // Keys

    /** Stands in for the server and the phone's storage. */
    private inner class Fake(
        var saved: ChatKeyring? = null,
        var response: ChatKeys.Response? = null,
        var uid: String? = "ann",
    ) : ChatKeyStore {
        var fetches = 0
        /** Never answers, like a bad connection. */
        var hangs = false

        override fun load(): ChatKeyring? = saved
        override fun save(keyring: ChatKeyring?) {
            saved = keyring
        }

        fun keys(scope: TestScope) = ChatKeys(this, scope.backgroundScope, { uid }, { scope.currentTime }) {
            fetches++
            if (hangs) awaitCancellation()
            response ?: throw IOException("offline")
        }
    }

    private fun response(vararg chats: String = arrayOf("chat-1")) = ChatKeys.Response(chats.associateWith { key }, true)

    private fun ring(encrypts: Boolean = true, uid: String = "ann") = ChatKeyring(uid, mapOf("chat-1" to key), encrypts, 0)

    @Test
    fun missingKeyIsFetchedOnceAndTold() = runTest {
        val fake = Fake(response = response())
        val keys = fake.keys(this)
        assertNull(keys.open(fromServer, "chat-1"))
        assertNull(keys.open(fromServer, "chat-1"))
        keys.refresh()
        runCurrent()
        assertEquals(1, keys.changes.value)
        assertEquals("Dinner at 6? 🍕", keys.open(fromServer, "chat-1"))
        assertEquals(setOf("chat-1"), fake.saved?.keys?.keys)
        assertEquals(1, fake.fetches)
    }

    @Test
    fun savedKeysWorkOffline() = runTest {
        val fake = Fake(saved = ring())
        val keys = fake.keys(this)
        assertEquals("Dinner at 6? 🍕", keys.open(fromServer, "chat-1"))
        keys.prepare("chat-1")
        assertEquals("Hi", MessageCipher.open(keys.textToStore("Hi", "chat-1"), key))
        runCurrent()
        assertEquals(0, fake.fetches)
    }

    @Test
    fun triesAgainAfterAFailure() = runTest {
        val fake = Fake()
        val keys = fake.keys(this)
        assertNull(keys.open(fromServer, "chat-1"))
        runCurrent()
        fake.response = response()
        advanceTimeBy(ChatKeys.FIRST_RETRY_MS + 1)
        assertEquals("Dinner at 6? 🍕", keys.open(fromServer, "chat-1"))
        assertEquals(2, fake.fetches)
    }

    @Test
    fun refreshesAtMostHourly() = runTest {
        val fake = Fake(saved = ring(), response = response())
        val keys = fake.keys(this)
        keys.refresh()
        runCurrent()
        assertEquals(0, fake.fetches)
        advanceTimeBy(ChatKeys.MAX_AGE_MS + 1)
        keys.refresh()
        runCurrent()
        keys.refresh()
        runCurrent()
        assertEquals(1, fake.fetches)
        // The same keys: nothing to read again.
        assertEquals(0, keys.changes.value)
    }

    @Test
    fun newChatWaitsForItsKeyBeforeSending() = runTest {
        val fake = Fake(saved = ring(), response = response("chat-1", "new"))
        val keys = fake.keys(this)
        keys.prepare("new")
        assertTrue(MessageCipher.isSealed(keys.textToStore("Hi", "new")))
        keys.prepare("new")
        assertEquals(1, fake.fetches)
    }

    @Test
    fun staysPlainUntilTurnedOnOrWithoutAKey() = runTest {
        val off = Fake(saved = ring(encrypts = false))
        val offKeys = off.keys(this)
        offKeys.prepare("other")
        assertEquals("Hi", offKeys.textToStore("Hi", "chat-1"))
        assertEquals("Dinner at 6? 🍕", offKeys.open(fromServer, "chat-1"))
        assertEquals(0, off.fetches)

        // The message doesn't wait long for a bad connection.
        val slow = Fake(saved = ring()).apply { hangs = true }
        val slowKeys = slow.keys(this)
        slowKeys.prepare("other")
        assertEquals(ChatKeys.MAX_WAIT_MS, currentTime)
        assertEquals("Hi", slowKeys.textToStore("Hi", "other"))
    }

    @Test
    fun signOutForgetsTheKeys() = runTest {
        val fake = Fake(saved = ring(), response = response())
        val keys = fake.keys(this)
        // An answer that arrives after signing out isn't kept.
        assertNull(keys.open(fromServer, "new"))
        fake.uid = null
        keys.forget()
        runCurrent()
        assertNull(fake.saved)
        assertNull(keys.open(fromServer, "chat-1"))
    }

    @Test
    fun keysOfSomeoneElseAreNotUsed() = runTest {
        val keys = Fake(saved = ring(uid = "bob")).keys(this)
        assertNull(keys.open(fromServer, "chat-1"))
        assertEquals("Hi", keys.textToStore("Hi", "chat-1"))
    }

    @Test
    fun keyringIsSavedAndNeverPrinted() {
        val ring = ring()
        assertEquals(ring, ChatKeyring.fromJson(ring.toJson()))
        assertFalse(keyText in ring.toString())
    }

    @Test
    fun readsTheServersAnswer() {
        val answer = ChatKeys.Response.from(
            mapOf("keys" to mapOf("chat-1" to keyText, "broken" to "?"), "encrypt" to true),
        )
        assertEquals(mapOf("chat-1" to key), answer.keys)
        assertTrue(answer.encrypt)
        assertTrue(runCatching { ChatKeys.Response.from(null) }.isFailure)
    }

    // Messages

    private fun message(text: String, keys: ChatKeys) = FirestoreMapper.message(
        "m", "chat-1", mapOf("senderId" to "ann", "type" to "text", "text" to text, "createdAt" to 1L), keys = keys,
    )!!

    private fun chat(preview: String, keys: ChatKeys) = FirestoreMapper.chat(
        "chat-1",
        mapOf(
            "memberIds" to listOf("ann", "bob"), "createdBy" to "ann", "createdAt" to 1L, "updatedAt" to 1L,
            "lastMessageText" to preview,
        ),
        keys,
    )!!

    @Test
    fun encryptedAndOlderMessagesAreReadable() = runTest {
        val keys = Fake(saved = ring()).keys(this)
        assertEquals("Dinner at 6? 🍕", message(fromServer, keys).text)
        assertEquals("Older", message("Older", keys).text)
        assertEquals("Dinner at 6? 🍕", chat(fromServer, keys).lastMessageText)
        assertEquals("Older", chat("Older", keys).lastMessageText)
    }

    @Test
    fun unreadableTextIsNeverShownCopiedOrEdited() = runTest {
        val keys = Fake().keys(this)
        val message = message(fromServer, keys)
        assertEquals("New message", MessageHelpers.previewText(message))
        assertNull(MessageHelpers.copyableText(message))
        assertFalse(MessageEditing.canEdit(message, "ann"))
        assertEquals("New message", chat(fromServer, keys).lastMessageText)
    }

    @Test
    fun realTextShowsOnceTheKeyArrives() = runTest {
        val fake = Fake(response = response())
        val keys = fake.keys(this)
        // A listener that reports one snapshot and then stays quiet.
        val texts = flow {
            emit(fromServer)
            awaitCancellation()
        }.readWith(keys) { message(it, keys).text }
        assertEquals("Dinner at 6? 🍕", texts.first { it != null })
    }
}
