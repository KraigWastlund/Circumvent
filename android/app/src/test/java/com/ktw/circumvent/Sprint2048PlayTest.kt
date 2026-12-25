package com.ktw.circumvent

import com.ktw.circumvent.data.DraftStorage
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.SprintMoves
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.Slide
import com.ktw.circumvent.model.SprintEntry
import com.ktw.circumvent.model.SprintGame
import com.ktw.circumvent.model.SprintResults
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.Sprint2048Play
import com.ktw.circumvent.ui.SprintContent
import com.ktw.circumvent.ui.SprintSession.Phase
import com.ktw.circumvent.ui.SprintTexts
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

private class SprintStorage : DraftStorage {
    val entries = mutableMapOf<String, String>()
    override fun keys() = entries.keys.toSet()
    override fun get(key: String) = entries[key]
    override fun set(key: String, value: String?) {
        if (value == null) entries.remove(key) else entries[key] = value
    }
}

/** A server with the first example game, played by "ann". It plays the moves again, as the real one does. */
private class FakeSprint : FakeGameSource() {
    val example = SprintExamples.games.first()
    val seed = example.getLong("seed")
    val moves = SprintExamples.moves(example)
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben")))
    var results = SprintResults(mapOf("ben" to 500), mapOf("ben" to 64))
    var msLeft = 180_000L
    var joins = 0
    val sent = mutableListOf<Pair<List<Slide>, Int>>()
    var failure: GameException? = null

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> =
        game.map { Reading.Value(results, fromCache = false) }

    private fun result() = SprintEntry.Played(results.scores["ann"] ?: 0, results, game.value.isFinished)

    override suspend fun joinSprint(chatId: String, gameId: String): SprintEntry {
        joins++
        failure?.let { throw it }
        if ("ann" in game.value.playedIds) return result()
        game.value = game.value.let { it.copy(playerIds = (it.playerIds + "ann").distinct()) }
        return SprintEntry.Start(seed, msLeft)
    }

    override suspend fun submitSprint(chatId: String, gameId: String, moves: List<Slide>, score: Int): SprintEntry.Played {
        sent += moves to score
        failure?.let { throw it }
        val replay = SprintGame(seed)
        moves.forEach { replay.play(it)!! }
        assertEquals(replay.score, score)
        results = SprintResults(results.scores + ("ann" to replay.score), results.topTiles + ("ann" to replay.topTile))
        game.value = game.value.let { it.copy(playedIds = it.playedIds + "ann") }
        return result()
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class Sprint2048PlayTest {
    private val server = FakeSprint()
    private val storage = SprintStorage()

    private fun TestScope.games() = ChatGames("chat1", "ann", backgroundScope, server, sprintMoves = { SprintMoves(storage) })

    private fun TestScope.open(today: TodaysGame? = null): Sprint2048Play =
        Sprint2048Play("game1", games(), SprintMoves(storage), clock = { currentTime }, today = today).also { runCurrent() }

    private fun content(play: Sprint2048Play) = SprintContent.of(play.session, play.followed.value, "ann") { it }

    private fun TestScope.start(play: Sprint2048Play) {
        play.play()
        runCurrent()
    }

    private fun TestScope.pass(millis: Long) {
        advanceTimeBy(millis)
        runCurrent()
    }

    @Test
    fun untilTheTimeIsUp() = runTest {
        val play = open()
        assertEquals(0, server.joins)
        assertTrue((content(play) as SprintContent.Ready).canPlay)
        start(play)
        val board = content(play) as SprintContent.Board
        assertEquals(180, board.secondsLeft)
        assertNull(board.motion)
        val moves = server.moves.take(20)
        moves.forEachIndexed { index, move ->
            play.slide(move)
            assertEquals(index + 1, play.session.motion?.number)
        }
        assertEquals(server.example.getJSONArray("turns").getJSONObject(19).getInt("score"), play.session.score)
        assertEquals(moves.joinToString("") { it.ordinal.toString() }, storage.entries["ann/game1"])
        pass(1000)
        assertEquals(179, play.session.secondsLeft)
        pass(178_999)
        assertEquals(1, play.session.secondsLeft)
        assertTrue(server.sent.isEmpty())
        pass(1)
        assertEquals(listOf(moves), server.sent.map { it.first })
        // Too late.
        play.slide(server.moves[20])
        val results = content(play) as SprintContent.Results
        assertEquals("You scored ${play.session.score} points", results.own)
        assertEquals(setOf("ann", "ben"), results.scores.map { it.uid }.toSet())
        assertFalse(results.scores.any { it.isWinner })
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun untilNoMoveIsLeft() = runTest {
        val play = open()
        start(play)
        server.moves.forEach(play::slide)
        assertTrue((content(play) as SprintContent.Board).isStuck)
        pass(1_499)
        assertTrue(server.sent.isEmpty())
        pass(1)
        assertEquals(listOf(server.moves to server.example.getInt("score")), server.sent)
        assertEquals(Phase.RESULTS, play.session.phase)
        // The time doesn't send them once more.
        pass(200_000)
        assertEquals(1, server.sent.size)
        assertEquals(server.example.getInt("topTile"), (content(play) as SprintContent.Results).scores.first { it.uid == "ann" }.topTile)
    }

    @Test
    fun aMoveThatDoesNothingIsNotKept() = runTest {
        val play = open()
        start(play)
        val board = play.session.board
        val nothing = Slide.entries.firstOrNull { SprintGame(server.seed).play(it) == null }
        nothing?.let(play::slide)
        assertEquals(board, play.session.board)
        assertNull(play.session.motion)
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun theTimeRunsOnWhileTheScreenIsClosed() = runTest {
        val games = games()
        val play = Sprint2048Play("game1", games, SprintMoves(storage), clock = { currentTime })
        runCurrent()
        start(play)
        play.slide(server.moves.first())
        play.stop()
        assertTrue(play.isRunning)
        pass(180_000)
        assertEquals(1, server.sent.size)
        assertFalse(play.isRunning)
    }

    @Test
    fun openingAgainGoesOnWithTheSameGame() = runTest {
        val games = games()
        val play = games.open("game1", GameKind.SprintGame) as Sprint2048Play
        runCurrent()
        // Nothing has begun, so this one is of no use any more.
        play.stop()
        val again = games.open("game1", GameKind.SprintGame) as Sprint2048Play
        assertNotSame(play, again)
        again.play()
        again.stop()
        assertSame(again, games.open("game1", GameKind.SprintGame))
        assertNotSame(again, games.open("game2", GameKind.SprintGame))
    }

    @Test
    fun goesOnAfterTheAppWasClosed() = runTest {
        SprintMoves(storage).save("ann", "game1", server.moves.take(9))
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.msLeft = 30_500
        val play = open()
        assertEquals(31, play.session.secondsLeft)
        assertEquals(server.example.getJSONArray("turns").getJSONObject(8).getInt("score"), play.session.score)
        play.slide(server.moves[9])
        assertEquals(10, play.session.motion?.number)
        pass(30_500)
        assertEquals(server.moves.take(10), server.sent.single().first)
    }

    @Test
    fun sendsTheMovesWhenItIsOverMeanwhile() = runTest {
        SprintMoves(storage).save("ann", "game1", server.moves.take(9))
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.msLeft = 0
        assertEquals(Phase.RESULTS, open().session.phase)
        assertEquals(server.moves.take(9), server.sent.single().first)
    }

    @Test
    fun sendsAFullBoardAtOnceWhenOpenedAgain() = runTest {
        SprintMoves(storage).save("ann", "game1", server.moves)
        server.game.value = ChatGame(playerIds = listOf("ann"))
        assertEquals(Phase.RESULTS, open().session.phase)
        assertEquals(server.moves, server.sent.single().first)
    }

    @Test
    fun movesThatWereNotSentAreSentAgain() = runTest {
        val play = open()
        start(play)
        play.slide(server.moves.first())
        server.failure = GameException(null, "Offline")
        pass(180_000)
        assertEquals(SprintContent.SendFailed("Offline"), content(play))
        assertEquals(1, storage.entries["ann/game1"]?.length)
        server.failure = null
        play.retry()
        runCurrent()
        assertEquals(server.moves.take(1), server.sent.last().first)
        assertEquals(Phase.RESULTS, play.session.phase)
    }

    @Test
    fun theGameEndsOrIsDeletedMeanwhile() = runTest {
        val play = open()
        start(play)
        play.slide(server.moves.first())
        server.failure = GameException(Reason.ENDED)
        pass(180_000)
        assertEquals(Phase.RESULTS, play.session.phase)
        assertTrue(play.session.notice!!.startsWith("This game ended before your score"))
        assertTrue(storage.entries.isEmpty())

        server.failure = GameException(Reason.DELETED)
        val deleted = open()
        assertEquals(SprintContent.Message("This game was deleted."), content(deleted))
        assertFalse(deleted.isRunning)
    }

    @Test
    fun todaysGame() = runTest {
        assertEquals("Today's 2048 Sprint is already in this chat.", (content(open(TodaysGame.STARTED)) as SprintContent.Ready).notice)
        server.game.value = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        val results = content(open(TodaysGame.PLAYED)) as SprintContent.Results
        assertEquals("Today's 2048 Sprint is already played — come back tomorrow.", results.notice)
    }

    @Test
    fun signingOutDropsTheMoves() {
        val moves = SprintMoves(storage)
        moves.save("ann", "game1", listOf(Slide.UP, Slide.LEFT))
        moves.save("ben", "game1", listOf(Slide.DOWN))
        moves.keepOnly("ann")
        assertEquals(listOf(Slide.UP, Slide.LEFT), moves.load("ann", "game1"))
        assertTrue(moves.load("ben", "game1").isEmpty())
        moves.keepOnly(null)
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun card() {
        fun card(game: ChatGame, results: GameResults? = null) =
            GameCardState.of(GameKind.SprintGame, FollowedGame(game, results), "ann") { it.replaceFirstChar(Char::uppercase) }
        val scores = SprintResults(mapOf("ann" to 4520, "ben" to 0), mapOf("ann" to 512, "ben" to 4))
        assertEquals("Continue", card(ChatGame(playerIds = listOf("ann"))).action)
        // No scores or tiles before the game has ended.
        assertTrue(card(ChatGame(playerIds = listOf("ann", "ben"), playedIds = listOf("ann")), scores).scores.isEmpty())
        val ended = card(ChatGame(isFinished = true, playedIds = listOf("ben", "ann")), scores)
        assertEquals(GameContract.sprint("resultTexts")["one"], ended.status)
        assertEquals(listOf("4,520", "0"), ended.scores.map { it.points })
        assertEquals("Ann, 4,520 points, highest tile 512, winner", ended.scores.first().spoken)
    }

    @Test
    fun texts() {
        val texts = GameContract.sprint("resultTexts")
        fun result(score: Int, vararg names: String) = SprintTexts.result(
            SprintTexts.scores(names.toList(), SprintResults(names.associateWith { score }, emptyMap())) { it },
        )
        assertEquals(texts["two"], result(4520, "Ann", "Ben"))
        assertEquals(texts["three"], result(980, "Ann", "Ben", "Cat"))
        assertEquals("Nobody played this game", result(0))
    }
}
