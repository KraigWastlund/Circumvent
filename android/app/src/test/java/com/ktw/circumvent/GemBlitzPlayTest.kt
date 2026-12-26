package com.ktw.circumvent

import androidx.compose.ui.geometry.Offset
import com.ktw.circumvent.data.DraftStorage
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GemMoves
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.GemBlitzEntry
import com.ktw.circumvent.model.GemBlitzResults
import com.ktw.circumvent.model.GemMove
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.allows
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.GemBlitzContent
import com.ktw.circumvent.ui.GemBlitzPlay
import com.ktw.circumvent.ui.GemBlitzSession.Phase
import com.ktw.circumvent.ui.GemBlitzTexts
import com.ktw.circumvent.ui.GemMotion
import com.ktw.circumvent.ui.GemScene
import com.ktw.circumvent.ui.neighborTowards
import com.ktw.circumvent.ui.popupOf
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private class MemoryStorage : DraftStorage {
    val entries = mutableMapOf<String, String>()
    override fun keys() = entries.keys.toSet()
    override fun get(key: String) = entries[key]
    override fun set(key: String, value: String?) {
        if (value == null) entries.remove(key) else entries[key] = value
    }
}

/** A server with the second example game, played by "ann". */
private class FakeGems : FakeGameSource() {
    val example = GemExamples.games[1]
    val moves = GemExamples.numbers(example.getJSONArray("moves")).map { GemMove.of(it)!! }
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben")))
    var joins = 0
    val sent = mutableListOf<Pair<List<GemMove>, Int>>()
    var resultsRead = 0
    var failure: GameException? = null

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> {
        resultsRead++
        return game.map { Reading.Value(result().results, fromCache = false) }
    }

    private fun result() = GemBlitzEntry.Played(8360, GemBlitzResults(mapOf("ben" to 2960, "ann" to 8360)), game.value.isFinished)

    override suspend fun joinGemBlitz(chatId: String, gameId: String): GemBlitzEntry {
        joins++
        failure?.let { throw it }
        if ("ann" in game.value.playedIds) return result()
        game.value = game.value.let { it.copy(playerIds = (it.playerIds + "ann").distinct()) }
        return GemBlitzEntry.Start(example.getLong("seed"))
    }

    override suspend fun submitMoves(chatId: String, gameId: String, moves: List<GemMove>, score: Int): GemBlitzEntry.Played {
        sent += moves to score
        failure?.let { throw it }
        game.value = game.value.let { it.copy(playedIds = it.playedIds + "ann") }
        return result()
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class GemBlitzPlayTest {
    private val server = FakeGems()
    private val storage = MemoryStorage()

    private fun TestScope.open(today: TodaysGame? = null): GemBlitzPlay =
        ChatGames("chat1", "ann", backgroundScope, server, { GemMoves(storage) })
            .open("game1", GameKind.GemBlitzGame, today).also { runCurrent() } as GemBlitzPlay

    private fun content(play: GemBlitzPlay) = GemBlitzContent.of(play.session, play.followed.value, "ann") { it }

    private fun TestScope.start(play: GemBlitzPlay) {
        play.play()
        runCurrent()
    }

    private fun TestScope.make(play: GemBlitzPlay, moves: List<GemMove>) = moves.forEach {
        play.swap(it)
        play.shown(play.session.motion!!)
        runCurrent()
    }

    @Test
    fun aWholeGame() = runTest {
        val play = open()
        assertEquals(0, server.joins)
        assertTrue((content(play) as GemBlitzContent.Ready).canPlay)
        start(play)
        make(play, server.moves.dropLast(1))
        assertEquals(1, play.session.movesLeft)
        assertEquals(0, server.resultsRead)
        assertTrue(server.sent.isEmpty())

        play.swap(server.moves.last())
        runCurrent()
        // Not before the last move has been seen.
        assertTrue(server.sent.isEmpty())
        assertFalse((content(play) as GemBlitzContent.Board).canMove)
        play.shown(play.session.motion!!)
        assertEquals(GemBlitzContent.Sending, content(play))
        runCurrent()
        assertEquals(listOf(server.moves to 8360), server.sent)
        val results = content(play) as GemBlitzContent.Results
        assertEquals("You scored 8,360 points", results.own)
        assertEquals(listOf("ann", "ben"), results.scores.map { it.uid })
        assertFalse(results.scores.any { it.isWinner })
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun aRefusedSwapCostsNothing() = runTest {
        val play = open()
        start(play)
        val board = play.session.board
        val refused = (0..127).mapNotNull(GemMove::of).first { !board.allows(it) }
        play.swap(refused)
        assertEquals(GemMotion.Refusal(refused), play.session.motion)
        assertEquals(20, play.session.movesLeft)
        // Nothing else while it goes back.
        play.swap(server.moves.first())
        assertEquals(20, play.session.movesLeft)
        play.shown(play.session.motion!!)
        assertTrue(play.session.canMove)
        assertEquals(board, play.session.board)
    }

    @Test
    fun goesOnWhereItWasLeft() = runTest {
        val first = open()
        start(first)
        make(first, server.moves.take(7))
        // Closed while this one is still moving.
        first.swap(server.moves[7])
        first.stop()

        val again = open()
        assertEquals(first.session.board, again.session.board)
        assertEquals(first.session.score, again.session.score)
        assertEquals(12, again.session.movesLeft)
        assertNull(again.session.motion)
        make(again, server.moves.drop(8))
        assertEquals(server.moves, server.sent.single().first)
    }

    @Test
    fun aScoreThatWasNotSentIsSentAgain() = runTest {
        val play = open()
        start(play)
        server.failure = GameException(null, "Offline")
        make(play, server.moves)
        assertEquals(GemBlitzContent.SendFailed("Offline"), content(play))
        play.stop()

        // Also after closing the game.
        server.failure = null
        val again = open()
        runCurrent()
        assertEquals(2, server.sent.size)
        assertTrue(content(again) is GemBlitzContent.Results)
    }

    @Test
    fun retrying() = runTest {
        val play = open()
        start(play)
        server.failure = GameException(null, "Offline")
        make(play, server.moves)
        server.failure = null
        play.retry()
        runCurrent()
        assertEquals(Phase.RESULTS, play.session.phase)
    }

    @Test
    fun theGameEndsOrIsDeletedMeanwhile() = runTest {
        val play = open()
        start(play)
        server.failure = GameException(Reason.ENDED)
        make(play, server.moves)
        assertEquals(Phase.RESULTS, play.session.phase)
        assertTrue(play.session.notice!!.startsWith("This game ended before you were done"))

        storage.entries.clear()
        server.failure = GameException(Reason.DELETED)
        assertEquals(GemBlitzContent.Message("This game was deleted."), content(open()))
    }

    @Test
    fun todaysGame() = runTest {
        assertEquals("Today's Gem Blitz is already in this chat.", (content(open(TodaysGame.STARTED)) as GemBlitzContent.Ready).notice)
        server.game.value = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        val results = content(open(TodaysGame.PLAYED)) as GemBlitzContent.Results
        assertEquals("Today's Gem Blitz is already played — come back tomorrow.", results.notice)
        assertNull((content(open()) as GemBlitzContent.Results).notice)
    }

    @Test
    fun savedMovesBelongToOnePerson() {
        val moves = GemMoves(storage)
        moves.save("ann", "game1", listOf(GemMove(0, 1), GemMove(0, 8)))
        assertEquals(listOf(GemMove(0, 1), GemMove(0, 8)), moves.load("ann", "game1"))
        assertTrue(moves.load("ben", "game1").isEmpty())
        moves.keepOnly("ann")
        assertEquals(2, moves.load("ann", "game1").size)
        moves.keepOnly(null)
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun card() {
        fun card(game: ChatGame, results: GameResults? = null) =
            GameCardState.of(GameKind.GemBlitzGame, FollowedGame(game, results), "ann") { it.replaceFirstChar(Char::uppercase) }
        assertEquals("Play", card(ChatGame()).action)
        assertEquals("Continue", card(ChatGame(playerIds = listOf("ann"))).action)
        val waiting = card(ChatGame(playerIds = listOf("ann", "ben"), playedIds = listOf("ann")), GemBlitzResults(mapOf("ann" to 5)))
        assertTrue(waiting.scores.isEmpty())
        val ended = card(
            ChatGame(isFinished = true, playerIds = listOf("ann", "ben"), playedIds = listOf("ben", "ann")),
            GemBlitzResults(mapOf("ann" to 4520, "ben" to 980)),
        )
        assertEquals(GameContract.gemBlitz("resultTexts")["one"], ended.status)
        assertEquals(listOf("4,520", "980"), ended.scores.map { it.points })
    }

    @Test
    fun resultTexts() {
        val texts = GameContract.gemBlitz("resultTexts")
        fun result(score: Int, vararg names: String) =
            GemBlitzTexts.result(GemBlitzTexts.scores(names.toList(), names.associateWith { score }) { it })
        assertEquals(texts["two"], result(4520, "Ann", "Ben"))
        assertEquals(texts["three"], result(980, "Ann", "Ben", "Cat"))
        assertEquals("Nobody played this game", result(0))
    }

    @Test
    fun swipes() {
        assertNull(neighborTowards(0, 0, Offset(5f, 3f), 10f))
        assertEquals(1, neighborTowards(0, 0, Offset(12f, 3f), 10f))
        assertEquals(8, neighborTowards(0, 0, Offset(3f, 12f), 10f))
        assertEquals(9, neighborTowards(2, 1, Offset(3f, -12f), 10f))
        assertNull(neighborTowards(0, 0, Offset(-12f, 3f), 10f))
        assertNull(neighborTowards(7, 7, Offset(0f, 12f), 10f))
    }

    @Test
    fun popupsSayPointsAndCascade() = runTest {
        val play = open()
        start(play)
        make(play, server.moves.take(1))
        play.swap(server.moves[1])
        val steps = (play.session.motion as GemMotion.Turn).turn.steps
        assertEquals("+${steps[0].points}", popupOf(GemScene.Fall(steps[0], 1), 0.5f)!!.text)
        assertTrue(popupOf(GemScene.Fall(steps[1], 2), 0.5f)!!.text.endsWith("×2"))
        assertNull(popupOf(GemScene.Still(play.session.board), 0f))
    }
}
