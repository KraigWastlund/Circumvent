package com.ktw.circumvent

import com.ktw.circumvent.data.FirestoreMapper
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GameMapper
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.LetterMark.ABSENT
import com.ktw.circumvent.model.LetterMark.CORRECT
import com.ktw.circumvent.model.LetterMark.PRESENT
import com.ktw.circumvent.model.MessageHelpers
import com.ktw.circumvent.model.WordGuessState
import com.ktw.circumvent.util.MessageEditing
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The examples the server's own tests and the iPhone's use too. */
internal object GameContract {
    private val file = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "firebase/tests/gameContract.json") }.first { it.exists() }
    private val all = JSONObject(file.readText())
    val wordGuess = plain(all.getJSONObject("wordGuess")) as Map<*, *>
    val refusals = plain(all.getJSONObject("refusals")) as Map<*, *>
    val triviaCard = plain(all.getJSONObject("card")) as Map<*, *>

    fun at(vararg path: String): Any? = path.fold(wordGuess as Any?) { value, key -> (value as Map<*, *>)[key] }

    @Suppress("UNCHECKED_CAST")
    fun map(vararg path: String) = at(*path) as Map<String, Any?>

    private fun plain(value: Any?): Any? = when (value) {
        is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
        is JSONArray -> List(value.length()) { plain(value.get(it)) }
        else -> value
    }
}

class GameMapperTest {
    @Test
    fun requestsAreWhatTheServerExpects() {
        assertEquals(GameContract.at("startGame", "request"), GameMapper.startRequest("chat1", GameKind.WORD_GUESS))
        assertEquals(GameContract.at("joinGame", "request"), GameMapper.joinRequest("chat1", "game1"))
        assertEquals(GameContract.at("guessWord", "request"), GameMapper.guessRequest("chat1", "game1", "PAPER", 0))
        assertEquals("game1", GameMapper.startedId(GameContract.at("startGame", "reply")))
    }

    @Test
    fun repliesWhilePlaying() {
        assertEquals(WordGuessState.Playing(emptyList()), GameMapper.state(GameContract.at("joinGame", "replyBeforeGuessing")))
        val state = GameMapper.state(GameContract.at("guessWord", "reply")) as WordGuessState.Playing
        assertEquals("PAPER", state.guesses.single().word)
        assertEquals(listOf(PRESENT, PRESENT, CORRECT, PRESENT, ABSENT), state.guesses.single().marks)
    }

    @Test
    fun repliesOnceDone() {
        val last = GameMapper.state(GameContract.at("guessWord", "lastReply")) as WordGuessState.Done
        assertEquals("APPLE", last.results.word)
        assertFalse(last.isFinished)
        val done = GameMapper.state(GameContract.at("joinGame", "replyAfterPlaying")) as WordGuessState.Done
        assertTrue(done.isFinished)
        assertEquals(setOf("ann", "ben"), done.results.patterns.keys)
        assertEquals(6, done.results.patterns.getValue("ben").size)
        assertEquals(done.results, GameMapper.results(GameContract.map("results")))
    }

    @Test
    fun brokenRepliesAreRefused() {
        assertNull(GameMapper.state(null))
        assertNull(GameMapper.state(mapOf("questions" to emptyList<Any>())))
        assertNull(GameMapper.state(mapOf("board" to mapOf("guesses" to listOf("paper"), "marks" to emptyList<String>()))))
        assertNull(GameMapper.state(mapOf("board" to mapOf("guesses" to listOf("paper"), "marks" to listOf("ppxpa")))))
        assertNull(GameMapper.state(mapOf("board" to mapOf("guesses" to listOf("paper"), "marks" to listOf("ppcpaz")))))
    }

    @Test
    fun gameDocuments() {
        assertEquals(ChatGame(false, listOf("ann", "ben"), listOf("ann")), GameMapper.game(GameContract.map("openGame")))
        assertTrue(GameMapper.game(GameContract.map("finishedGame"))!!.isFinished)
        assertNull(GameMapper.game(GameContract.map("openGame") + ("kind" to "trivia")))
    }

    @Test
    fun cardsAreNotTextToCopyOrEdit() {
        fun message(card: Map<*, *>) = FirestoreMapper.message(
            "game1", "chat1", card.entries.associate { it.key as String to it.value } + ("createdAt" to 1L),
        )!!
        val card = message(GameContract.map("card"))
        assertEquals(GameKind.WORD_GUESS, card.game)
        assertEquals(GameContract.at("chatPreview"), MessageHelpers.previewText(card))
        // Trivia can't be played here, so its card keeps showing its text.
        val trivia = message(GameContract.triviaCard)
        assertNull(trivia.game)
        assertEquals("Ann started Trivia. Update Yak Yak to play.", MessageHelpers.previewText(trivia))
        for (message in listOf(card, trivia)) {
            assertNull(MessageHelpers.copyableText(message))
            assertFalse(MessageEditing.canEdit(message, "ann"))
        }
        assertNull(message(GameContract.map("card") + ("deleted" to true)).game)
    }

    @Test
    fun everyRefusalIsKnown() {
        assertEquals(GameContract.refusals.keys, Reason.entries.map { it.wire }.toSet())
        for (reason in Reason.entries) {
            assertEquals(reason, GameException.of("FAILED_PRECONDITION", mapOf("reason" to reason.wire), "x").reason)
            // The app's own words for this one say what to do on its screen.
            if (reason != Reason.NOT_JOINED) assertEquals(GameContract.refusals[reason.wire], reason.text)
        }
        assertEquals(Reason.NOT_READY, GameException.of("NOT_FOUND", null, "x").reason)
        assertEquals("Offline", GameException.of("UNAVAILABLE", null, "Offline").message)
    }
}
