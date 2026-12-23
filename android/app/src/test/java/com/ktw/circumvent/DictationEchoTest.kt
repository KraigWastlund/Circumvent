package com.ktw.circumvent

import com.ktw.circumvent.util.DictationEcho
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DictationEchoTest {
    private val now = 1_000_000L
    private val sent = "Can you pick up the kids at five and bring them home"

    private fun echo(text: String = sent, words: Boolean = true) =
        DictationEcho().apply { messageSent(text, mayBeDictated = words, nowMs = now) }

    @Test
    fun clearsSecondHalfWrittenBackAfterSend() {
        val echo = echo()
        assertFalse(echo.shouldClear("", now))
        assertTrue(echo.shouldClear("at five and bring them home", now + 400))
        // Punctuation, capitals and a revised word still count, and so does the full text.
        assertTrue(echo.shouldClear("At 5 and bring them home.", now + 1_000))
        assertTrue(echo.shouldClear(sent, now + 1_500))
    }

    @Test
    fun eachLateWriteExtendsTheWindow() {
        val echo = echo()
        assertTrue(echo.shouldClear("bring them home", now + 8_000))
        assertTrue(echo.shouldClear("bring them home", now + 16_000))
        assertFalse(echo.shouldClear("bring them home", now + 27_000))
    }

    @Test
    fun clearsTextWrittenBackWordByWord() {
        val echo = echo("Yeah, I just fixed push notifications")
        assertFalse(echo.shouldClear("Yeah,", now + 1_000))
        assertTrue(echo.shouldClear("Yeah, I", now + 1_200))
        assertFalse(echo.shouldClear("just", now + 1_400))
        assertTrue(echo.shouldClear("just fixed", now + 1_600))
        assertTrue(echo.shouldClear("push notifications", now + 1_800))
    }

    @Test
    fun clearsOnlyTheLastWordRightAfterSend() {
        assertTrue(echo().shouldClear("home", now + 500))
        assertTrue(echo().shouldClear("Home. ", now + 500))
        assertFalse(echo().shouldClear("kids", now + 500))
        assertFalse(echo().shouldClear("home", now + 2_000))
        assertFalse(echo().shouldClear("h", now + 500))
    }

    @Test
    fun keepsTypedTextAfterADictatedMessage() {
        val echo = echo()
        for (draft in listOf("b", "br", "bring", "bring them", "bring them home")) {
            assertFalse(draft, echo.shouldClear(draft, now + 1_000))
        }
    }

    @Test
    fun keepsEverythingAfterAMessageTypedLetterByLetter() {
        assertFalse(echo(words = false).shouldClear(sent, now + 500))
    }

    @Test
    fun keepsADifferentMessage() {
        assertFalse(echo().shouldClear("Also grab some milk", now + 1_000))
    }

    @Test
    fun nothingClearedBeforeASendOrAfterReset() {
        assertFalse(DictationEcho().shouldClear(sent, now))
        assertFalse(echo().apply { reset() }.shouldClear(sent, now + 1_000))
    }
}
