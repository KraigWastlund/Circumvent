package com.ktw.circumvent

import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.TodaysWordGuess
import com.ktw.circumvent.model.WordGuessResults
import com.ktw.circumvent.model.WordGuessState
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.WordGuessContent
import com.ktw.circumvent.ui.WordGuessPlay
import com.ktw.circumvent.ui.WordGuessSession.Phase
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A server with one game, played by "ann". */
private class FakeGames : FakeGameSource() {
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben")))
    var board = emptyList<JudgedGuess>()
    var joins = 0
    val sent = mutableListOf<Pair<String, Int>>()
    var resultsRead = 0
    var failure: GameException? = null

    /** The guess counts, but the reply doesn't arrive. */
    var losesReply = false

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> = flow {
        resultsRead++
        emit(Reading.Value(results(), fromCache = false))
        kotlinx.coroutines.awaitCancellation()
    }

    private fun results() = WordGuessResults("APPLE", mapOf("ben" to pattern("ccccc"), "ann" to board.map { it.marks }))

    override suspend fun join(chatId: String, gameId: String): WordGuessState {
        joins++
        failure?.let { throw it }
        game.value = game.value.let { it.copy(playerIds = (it.playerIds + "ann").distinct()) }
        return state()
    }

    override suspend fun guess(chatId: String, gameId: String, word: String, turn: Int): WordGuessState {
        sent += word to turn
        failure?.let { throw it }
        if (turn == board.size) {
            board = board + guess(word, if (word == "APPLE") "ccccc" else "aaaaa")
            if (isDone) game.value = game.value.let { it.copy(playedIds = it.playedIds + "ann") }
        }
        if (losesReply) throw GameException(null, "Offline")
        return state()
    }

    private val isDone get() = board.size == 6 || board.lastOrNull()?.word == "APPLE"

    private fun state() =
        if (isDone) WordGuessState.Done(board, results(), isFinished = false) else WordGuessState.Playing(board)
}

@OptIn(ExperimentalCoroutinesApi::class)
class WordGuessPlayTest {
    private val server = FakeGames()

    private fun TestScope.open(today: TodaysWordGuess? = null): WordGuessPlay =
        ChatGames("chat1", "ann", backgroundScope, server).open("game1", GameKind.WordGuessGame, today)
            .also { runCurrent() } as WordGuessPlay

    private fun content(play: WordGuessPlay) =
        WordGuessContent.of(play.session, play.followed.value, "ann") { it }

    private fun TestScope.guess(play: WordGuessPlay, word: String) {
        word.forEach(play::type)
        play.enter()
        runCurrent()
    }

    @Test
    fun lookingTakesNoPlace() = runTest {
        val play = open()
        assertEquals(0, server.joins)
        play.play()
        runCurrent()
        assertEquals(Phase.GUESSING, play.session.phase)
    }

    @Test
    fun goesOnWhereItWasLeft() = runTest {
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.board = listOf(guess("PAPER", "ppcpa"))
        val play = open()
        assertEquals(1, server.joins)
        assertEquals(server.board, play.session.guesses)
        assertEquals(Phase.GUESSING, play.session.phase)
    }

    @Test
    fun aFailedReturnWaitsForATap() = runTest {
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.failure = GameException(null, "Offline")
        val play = open()
        assertEquals(Phase.READY, play.session.phase)
        assertEquals("Offline", play.session.problem)
        assertEquals(1, server.joins)
        server.failure = null
        play.play()
        runCurrent()
        assertEquals(Phase.GUESSING, play.session.phase)
    }

    @Test
    fun saysThatTodaysGameIsAlreadyThere() = runTest {
        val play = open(TodaysWordGuess.STARTED)
        val ready = content(play) as WordGuessContent.Ready
        assertEquals("Today's Word Guess is already in this chat.", ready.notice)
        assertTrue(ready.canPlay)
        play.play()
        runCurrent()
        guess(play, "APPLE")
        advanceTimeBy(5_000)
        // They played it just now.
        assertNull((content(play) as WordGuessContent.Results).notice)
    }

    @Test
    fun todaysGameGoesOnWhereItWasLeft() = runTest {
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.board = listOf(guess("PAPER", "ppcpa"))
        val play = open(TodaysWordGuess.STARTED)
        assertEquals(Phase.GUESSING, play.session.phase)
        assertEquals(server.board, play.session.guesses)
    }

    @Test
    fun saysToComeBackTomorrowOncePlayed() = runTest {
        server.game.value = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        server.board = listOf(guess("APPLE", "ccccc"))
        val results = content(open(TodaysWordGuess.PLAYED)) as WordGuessContent.Results
        assertEquals("Today's Word Guess is already played — come back tomorrow.", results.notice)
        assertEquals(server.board, results.guesses)
        // Only when they asked for a new game, not from the card.
        assertNull((content(open()) as WordGuessContent.Results).notice)
    }

    @Test
    fun typing() = runTest {
        val play = open()
        play.type('A')
        assertEquals("", play.session.typed)
        play.play()
        runCurrent()
        "APPLES".forEach(play::type)
        assertEquals("APPLE", play.session.typed)
        play.erase()
        play.enter()
        assertEquals("Not enough letters.", play.session.problem)
        assertEquals(1, play.session.refusals)
        assertTrue(server.sent.isEmpty())
        play.type('Y')
        assertNull(play.session.problem)
    }

    @Test
    fun wordsNotInTheListCostNothing() = runTest {
        val play = open()
        play.play()
        runCurrent()
        server.failure = GameException(Reason.NOT_A_WORD)
        guess(play, "ZZZZZ")
        assertEquals("ZZZZZ", play.session.typed)
        assertEquals("That's not in the word list.", play.session.problem)
        assertTrue(play.session.guesses.isEmpty())
        assertTrue(play.session.canType)
    }

    @Test
    fun aLostReplyDoesNotCostASecondGuess() = runTest {
        val play = open()
        play.play()
        runCurrent()
        server.losesReply = true
        guess(play, "PAPER")
        assertEquals("PAPER", play.session.typed)
        server.losesReply = false
        play.enter()
        runCurrent()
        assertEquals(listOf("PAPER" to 0, "PAPER" to 0), server.sent)
        assertEquals(1, server.board.size)
        assertEquals("", play.session.typed)

        // A different word after a lost reply stays, to be sent as the next guess.
        server.losesReply = true
        guess(play, "CRANE")
        server.losesReply = false
        repeat(5) { play.erase() }
        guess(play, "LIGHT")
        assertEquals(listOf("PAPER", "CRANE"), play.session.guesses.map { it.word })
        assertEquals("LIGHT", play.session.typed)
        play.enter()
        runCurrent()
        assertEquals(3, play.session.guesses.size)
    }

    @Test
    fun theLastGuessShowsBeforeTheResults() = runTest {
        val play = open()
        play.play()
        runCurrent()
        assertEquals(0, server.resultsRead)
        guess(play, "APPLE")
        assertEquals(Phase.REVEALING, play.session.phase)
        assertFalse(play.session.canType)
        advanceTimeBy(5_000)
        assertEquals(Phase.RESULTS, play.session.phase)
        assertEquals("APPLE", play.session.done?.results?.word)
        // Only now may the stored results be read.
        assertEquals(1, server.resultsRead)
    }

    @Test
    fun gameEndsOrIsDeletedMeanwhile() = runTest {
        val play = open()
        play.play()
        runCurrent()
        server.failure = GameException(Reason.ENDED)
        guess(play, "PAPER")
        assertEquals(Phase.RESULTS, play.session.phase)
        assertTrue(play.session.notice!!.startsWith("This game ended before you were done"))

        val other = ChatGames("chat1", "ann", backgroundScope, server).open("game1", GameKind.WordGuessGame) as WordGuessPlay
        server.failure = GameException(Reason.DELETED)
        runCurrent()
        assertTrue(other.session.isDeleted)
    }

    @Test
    fun cardsStopListeningOffScreenAndKeepWhatTheyShowed() = runTest {
        val games = ChatGames("chat1", "ann", backgroundScope, server)
        val card = launch { games.follow("game1").collect {} }
        runCurrent()
        assertEquals(1, server.game.subscriptionCount.value)
        assertEquals(setOf("ben"), games.people)
        card.cancel()
        advanceTimeBy(6_000)
        assertEquals(0, server.game.subscriptionCount.value)
        assertEquals(server.game.value, games.follow("game1").value.game)
    }
}
