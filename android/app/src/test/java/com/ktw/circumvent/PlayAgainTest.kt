package com.ktw.circumvent

import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GameMapper
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.StartedGame
import com.ktw.circumvent.model.TriviaLevel
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.OpenGame
import com.ktw.circumvent.ui.PlayAgain
import com.ktw.circumvent.ui.QuickDrawPlay
import com.ktw.circumvent.ui.Rematches
import com.ktw.circumvent.ui.TriviaPlay
import com.ktw.circumvent.ui.WordBombPlay
import com.ktw.circumvent.ui.WordGuessPlay
import com.ktw.circumvent.ui.rematchKind
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PlayAgainTest {
    private class FakeServer : FakeGameSource() {
        val asked = mutableListOf<Pair<GameKind, String>>()
        var reply = CompletableDeferred<StartedGame>()

        override suspend fun playAgain(chatId: String, kind: GameKind, gameId: String): StartedGame {
            asked += kind to gameId
            return reply.await()
        }
    }

    private val server = FakeServer()
    private val opened = mutableListOf<Triple<OpenGame, GameKind, StartedGame>>()

    private fun TestScope.games() = ChatGames("chat1", "ann", backgroundScope, server)

    private fun rematches(games: ChatGames) = Rematches(games) { from, kind, started -> opened += Triple(from, kind, started) }

    private fun PlayAgain?.tap() = this!!.onTap()

    @Test
    fun askingIsAsAgreedWithTheServer() {
        assertEquals(
            GameContract.trivia("playAgain", "request"),
            GameMapper.playAgainRequest("chat1", GameKind.QuickDrawGame, "game1"),
        )
        assertEquals(
            GameContract.trivia("playAgain", "requestForTrivia"),
            GameMapper.playAgainRequest("chat1", GameKind.TriviaGame(TriviaLevel.EASY), "game1"),
        )
        assertEquals(StartedGame("game2"), GameMapper.started(GameContract.trivia("playAgain", "reply")))
    }

    @Test
    fun onlyGamesThatCanBeRepeatedHaveIt() = runTest {
        val games = games()
        val daily = setOf(GameKind.WordGuessGame, GameKind.LinksGame, GameKind.SudokuGame)
        // Those that need nothing from a phone to open.
        val played = listOf(
            TriviaPlay("game1", GameKind.TriviaGame(TriviaLevel.HARD), games),
            WordBombPlay("game1", games, { 0 }, 0),
            QuickDrawPlay("game1", games) { 0 },
        )
        assertEquals(
            listOf(GameKind.TriviaGame(TriviaLevel.HARD), GameKind.WordBombGame, GameKind.QuickDrawGame),
            played.map { it.rematchKind },
        )
        assertTrue(played.none { it.rematchKind in daily })
        val wordGuess = WordGuessPlay("game1", games)
        assertNull(wordGuess.rematchKind)
        assertNull(rematches(games).of(wordGuess))
    }

    @Test
    fun opensTheRematchOnceHoweverOftenItIsTapped() = runTest {
        val games = games()
        val rematches = rematches(games)
        val play = QuickDrawPlay("game1", games) { 0 }
        assertEquals(false, rematches.of(play)?.isStarting)
        rematches.of(play).tap()
        rematches.of(play).tap()
        runCurrent()
        assertEquals(listOf<Pair<GameKind, String>>(GameKind.QuickDrawGame to "game1"), server.asked)
        assertEquals(true, rematches.of(play)?.isStarting)
        // Only in the game it was tapped in.
        assertEquals(false, rematches.of(QuickDrawPlay("other", games) { 0 })?.isStarting)

        server.reply.complete(StartedGame("game2"))
        runCurrent()
        assertEquals(listOf(Triple(play, GameKind.QuickDrawGame, StartedGame("game2"))), opened.toList())
        assertEquals(false, rematches.of(play)?.isStarting)
    }

    @Test
    fun saysWhyItDidNotWorkAndCanBeTriedAgain() = runTest {
        val games = games()
        val rematches = rematches(games)
        val play = QuickDrawPlay("game1", games) { 0 }
        rematches.of(play).tap()
        server.reply.completeExceptionally(GameException(Reason.NOBODY_TO_PLAY))
        runCurrent()
        val failed = rematches.of(play)
        assertNotNull(failed)
        assertFalse(failed!!.isStarting)
        assertEquals(Reason.NOBODY_TO_PLAY.text, failed.problem)
        assertNull(rematches.of(QuickDrawPlay("other", games) { 0 })?.problem)
        assertTrue(opened.isEmpty())

        server.reply = CompletableDeferred(StartedGame("game2"))
        rematches.of(play).tap()
        assertNull(rematches.of(play)?.problem)
        runCurrent()
        assertEquals("game2", opened.single().third.gameId)
    }
}
