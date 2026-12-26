package com.ktw.circumvent

import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.LinksGuess
import com.ktw.circumvent.model.LinksLevel
import com.ktw.circumvent.model.LinksMark
import com.ktw.circumvent.model.LinksResults
import com.ktw.circumvent.model.LinksState
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.LinksContent
import com.ktw.circumvent.ui.LinksPlay
import com.ktw.circumvent.ui.LinksSession.Phase
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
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
private class FakeLinks : FakeGameSource() {
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben")))
    var guesses = emptyList<LinksGuess>()
    var joins = 0
    val sent = mutableListOf<Pair<List<String>, Int>>()
    var seconds = 0
    var failure: GameException? = null

    /** The try counts, but the reply doesn't arrive. */
    var losesReply = false

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> = flow {
        emit(Reading.Value(results(), fromCache = false))
        kotlinx.coroutines.awaitCancellation()
    }

    private fun levels(words: List<String>) = words.map { word -> linksGroups.first { word in it.words }.level }

    private fun results() = LinksResults(
        linksGroups,
        mapOf("ben" to linksPattern("0123", "0123", "0123", "0123"), "ann" to guesses.map { levels(it.words) }),
        mapOf("ben" to 30, "ann" to seconds),
    )

    override suspend fun joinLinks(chatId: String, gameId: String): LinksState {
        joins++
        failure?.let { throw it }
        game.value = game.value.let { it.copy(playerIds = (it.playerIds + "ann").distinct()) }
        return state()
    }

    override suspend fun guessLinks(chatId: String, gameId: String, words: List<String>, turn: Int): LinksState {
        sent += words to turn
        failure?.let { throw it }
        if (turn == guesses.size) {
            val most = levels(words).groupingBy { it }.eachCount().values.max()
            guesses = guesses + LinksGuess(words, if (most == 4) LinksMark.CORRECT else if (most == 3) LinksMark.ONE_AWAY else LinksMark.WRONG)
            if (isDone) game.value = game.value.let { it.copy(playedIds = it.playedIds + "ann") }
        }
        if (losesReply) throw GameException(null, "Offline")
        return state()
    }

    private val right get() = guesses.filter { it.mark == LinksMark.CORRECT }
    private val isDone get() = right.size == 4 || guesses.size - right.size == 4

    private fun state(): LinksState = if (isDone) {
        LinksState.Done(guesses, results(), isFinished = false)
    } else {
        LinksState.Playing(linksWords, guesses, right.map { guess -> linksGroups.first { guess.words.first() in it.words } }, seconds)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class LinksPlayTest {
    private val server = FakeLinks()
    private val planets = linksGroups[0].words
    private val oneOfEach = linksGroups.map { it.words[0] }

    private fun TestScope.open(today: TodaysGame? = null): LinksPlay =
        LinksPlay("game1", ChatGames("chat1", "ann", backgroundScope, server), today, clock = { testScheduler.currentTime })
            .also { runCurrent() }

    private fun TestScope.started(): LinksPlay = open().also {
        it.play()
        runCurrent()
    }

    private fun content(play: LinksPlay) = LinksContent.of(play.session, play.followed.value, "ann") { it }

    private fun TestScope.submit(play: LinksPlay, words: List<String>) {
        play.deselectAll()
        words.forEach(play::toggle)
        play.submit()
        runCurrent()
    }

    @Test
    fun lookingTakesNoPlace() = runTest {
        val play = open()
        assertTrue((content(play) as LinksContent.Ready).canPlay)
        assertEquals(0, server.joins)
        play.play()
        runCurrent()
        assertEquals(linksWords, (content(play) as LinksContent.Board).words)
    }

    @Test
    fun goesOnWhereItWasLeft() = runTest {
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.guesses = listOf(LinksGuess(oneOfEach, LinksMark.WRONG), LinksGuess(planets, LinksMark.CORRECT))
        server.seconds = 75
        val board = content(open()) as LinksContent.Board
        assertEquals(1, server.joins)
        assertEquals(listOf(linksGroups[0]), board.found)
        assertEquals(linksWords - planets.toSet(), board.words)
        assertEquals(3 to 75, board.mistakesLeft to board.seconds)
    }

    @Test
    fun timeRunsOnFromWhatTheServerSaid() = runTest {
        server.seconds = 10
        val play = started()
        advanceTimeBy(5_001)
        assertEquals(15, play.session.seconds)
        server.seconds = 20
        submit(play, oneOfEach)
        assertEquals(20, play.session.seconds)
        play.stop()
        advanceTimeBy(5_000)
        assertEquals(20, play.session.seconds)
    }

    @Test
    fun selectsUpToFour() = runTest {
        val play = open()
        play.toggle("Mars")
        assertTrue(play.session.selected.isEmpty())
        play.play()
        runCurrent()
        linksWords.take(5).forEach(play::toggle)
        assertEquals(linksWords.take(4), play.session.selected)
        play.toggle(linksWords[1])
        assertFalse(play.session.canSubmit)
        play.submit()
        runCurrent()
        assertTrue(server.sent.isEmpty())
        play.shuffle()
        assertEquals(linksWords.sorted(), play.session.words.sorted())
        assertEquals(3, play.session.selected.size)
        play.deselectAll()
        assertTrue(play.session.selected.isEmpty())
    }

    @Test
    fun saysHowClosePeopleAre() = runTest {
        val play = started()
        submit(play, oneOfEach)
        assertEquals("Not a group.", play.session.message)
        submit(play, planets.take(3) + "Twix")
        assertEquals("One away!", play.session.message)
        assertEquals(2 to 2, play.session.misses to play.session.mistakesLeft)
        // They stay selected, to change one of them.
        assertEquals(4, play.session.selected.size)
        play.toggle("Twix")
        assertNull(play.session.message)
        play.toggle("Neptune")
        play.submit()
        runCurrent()
        assertEquals(listOf(LinksLevel.YELLOW), play.session.found.map { it.level })
        assertEquals(12, play.session.words.size)
        assertTrue(play.session.selected.isEmpty())
        assertEquals(2, play.session.misses)
    }

    @Test
    fun keepsTheShuffledOrder() = runTest {
        val play = started()
        play.shuffle()
        val order = play.session.words
        submit(play, planets)
        assertEquals(order - planets.toSet(), play.session.words)
    }

    @Test
    fun theSameFourAgainCostNothing() = runTest {
        val play = started()
        submit(play, oneOfEach)
        submit(play, oneOfEach.reversed())
        assertEquals("You already tried those four.", play.session.message)
        assertEquals(1, server.sent.size)
        assertEquals(3, play.session.mistakesLeft)
    }

    @Test
    fun aLostReplyDoesNotCostASecondTry() = runTest {
        val play = started()
        server.losesReply = true
        submit(play, planets)
        assertEquals("Offline", play.session.message)
        assertEquals(planets, play.session.selected)
        server.losesReply = false
        play.submit()
        runCurrent()
        assertEquals(listOf(planets to 0, planets to 0), server.sent)
        assertEquals(1, server.guesses.size)
        assertEquals(listOf(linksGroups[0]), play.session.found)
        assertNull(play.session.message)
    }

    @Test
    fun allGroupsShowBeforeTheResults() = runTest {
        val play = started()
        submit(play, planets)
        // Four different mistakes.
        for (last in 0..3) submit(play, listOf("Twix", "Snickers", "Giggle", linksGroups[3].words[last]))
        assertEquals(Phase.REVEALING, play.session.phase)
        val board = content(play) as LinksContent.Board
        assertEquals("No more mistakes left.", board.message)
        assertEquals(linksGroups, board.found)
        assertFalse(board.canSelect)
        advanceTimeBy(5_000)
        val results = content(play) as LinksContent.Results
        assertEquals("You found 1 of 4 groups", results.own)
        assertEquals(linksGroups, results.groups)
        assertEquals("2 people have played. The winner shows here when the game ends.", results.status)
        assertEquals(listOf("ann" to false, "ben" to false), results.scores.map { it.name to it.isWinner })
    }

    @Test
    fun saysToComeBackTomorrowOncePlayed() = runTest {
        server.game.value = ChatGame(isFinished = true, playerIds = listOf("ann", "ben"), playedIds = listOf("ann", "ben"))
        server.guesses = linksGroups.map { LinksGuess(it.words, LinksMark.CORRECT) }
        val results = content(open(TodaysGame.PLAYED)) as LinksContent.Results
        assertEquals("Today's Four of a Kind is already played — come back tomorrow.", results.notice)
        assertEquals("You found all 4 groups", results.own)
        assertEquals("ann won Four of a Kind with all 4 groups", results.status)
    }

    @Test
    fun gameEndsOrIsDeletedMeanwhile() = runTest {
        val play = started()
        server.failure = GameException(Reason.ENDED)
        submit(play, planets)
        assertEquals(Phase.RESULTS, play.session.phase)
        assertTrue(play.session.notice!!.startsWith("This game ended before you were done"))

        server.failure = GameException(Reason.DELETED)
        assertEquals(LinksContent.Message("This game was deleted."), content(open()))
    }
}
