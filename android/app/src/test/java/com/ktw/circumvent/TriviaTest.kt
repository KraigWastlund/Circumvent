package com.ktw.circumvent

import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.AnsweredTriviaQuestion
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.TriviaEntry
import com.ktw.circumvent.model.TriviaLevel
import com.ktw.circumvent.model.TriviaQuestion
import com.ktw.circumvent.model.TriviaResults
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.TriviaContent
import com.ktw.circumvent.ui.TriviaPlay
import com.ktw.circumvent.ui.TriviaSession
import com.ktw.circumvent.ui.TriviaSession.Phase
import com.ktw.circumvent.ui.TriviaTexts
import kotlinx.coroutines.CompletableDeferred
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

private val Hard = GameKind.TriviaGame(TriviaLevel.HARD)
private val choices = listOf("A", "B", "C", "D")

/** The right choice is always B. */
private val answered = List(10) { AnsweredTriviaQuestion("Question ${it + 1}", choices, answer = 1) }

/** A server with one game, played by "ann". */
private class FakeTrivia : FakeGameSource() {
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben")))
    var picks: List<Int>? = null
    var joins = 0
    val sent = mutableListOf<List<Int>>()
    var resultsRead = 0
    var failure: GameException? = null

    /** Holds back the reply to sending answers. */
    var gate: CompletableDeferred<Unit>? = null

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> {
        resultsRead++
        return game.map { Reading.Value(results(), fromCache = false) }
    }

    private fun results() = TriviaResults(answered, buildMap {
        put("ben", 6)
        picks?.let { all -> put("ann", all.count { it == 1 }) }
    })

    override suspend fun joinTrivia(chatId: String, gameId: String): TriviaEntry {
        joins++
        failure?.let { throw it }
        if (picks != null) return played()
        game.value = game.value.let { it.copy(playerIds = (it.playerIds + "ann").distinct()) }
        return TriviaEntry.Questions(answered.map { TriviaQuestion(it.text, it.choices) })
    }

    override suspend fun submit(chatId: String, gameId: String, answers: List<Int>): TriviaEntry.Played {
        sent += answers
        gate?.await()
        failure?.let { throw it }
        if (picks == null) picks = answers
        game.value = game.value.let { it.copy(playedIds = (it.playedIds + "ann").distinct()) }
        return played()
    }

    private fun played() = TriviaEntry.Played(picks!!.count { it == 1 }, picks!!, results(), game.value.isFinished)
}

@OptIn(ExperimentalCoroutinesApi::class)
class TriviaTest {
    private val server = FakeTrivia()
    private val names = mapOf("ann" to "Ann", "ben" to "Ben", "cat" to "Cat")

    private fun TestScope.open(): TriviaPlay =
        (ChatGames("chat1", "ann", backgroundScope, server).open("game1", Hard) as TriviaPlay).also { runCurrent() }

    private fun TestScope.started(): TriviaPlay = open().also {
        it.play()
        runCurrent()
    }

    /** Right for the first [right] questions. */
    private fun TestScope.answerAll(play: TriviaPlay, right: Int = 8) {
        repeat(10) {
            play.choose(if (it < right) 1 else 0)
            play.next()
        }
        runCurrent()
    }

    private fun content(play: TriviaPlay) = TriviaContent.of(play.session, play.followed.value, "ann", names::get)

    @Test
    fun fromPlayToTheResults() = runTest {
        val play = open()
        assertEquals("Hard Trivia", play.kind.title)
        assertEquals(0, server.joins)
        assertEquals(TriviaContent.Ready("1 person has played", canPlay = true, isJoining = false, problem = null), content(play))
        play.play()
        play.play()
        runCurrent()
        assertEquals(1, server.joins)

        // Not without a choice, which can still be changed.
        play.next()
        assertEquals(1, (content(play) as TriviaContent.Question).number)
        play.choose(7)
        assertNull(play.session.choice)
        play.choose(3)
        play.choose(1)
        play.next()
        val second = content(play) as TriviaContent.Question
        assertEquals(2 to null, second.number to second.choice)
        assertEquals("Question 2", second.question.text)
        // Neither the answers nor anyone's score before sending.
        assertEquals(0, server.resultsRead)

        repeat(9) {
            play.choose(if (it < 7) 1 else 0)
            play.next()
        }
        assertEquals(TriviaContent.Sending, content(play))
        runCurrent()
        assertEquals(listOf(List(8) { 1 } + listOf(0, 0)), server.sent)
        val results = content(play) as TriviaContent.Results
        assertEquals("You got 8 out of 10", results.own)
        assertEquals("2 people have played. The winner shows here when the game ends.", results.status)
        assertEquals(listOf("Ann" to "8", "Ben" to "6"), results.scores.map { it.name to it.points })
        assertTrue(results.scores.none { it.isWinner })
        assertEquals(TriviaContent.Answer("Question 1", "B", isRight = true, ownChoice = null), results.answers.first())
        assertEquals(TriviaContent.Answer("Question 10", "B", isRight = false, ownChoice = "A"), results.answers.last())

        server.game.value = server.game.value.copy(isFinished = true)
        runCurrent()
        val ended = content(play) as TriviaContent.Results
        assertEquals("Ann won Trivia with 8 out of 10", ended.status)
        assertEquals(listOf(true, false), ended.scores.map { it.isWinner })
    }

    @Test
    fun answersThatWereNotSentCanBeSentAgain() = runTest {
        val play = started()
        assertFalse(play.session.hasUnsentAnswers)
        play.choose(1)
        assertTrue(play.session.hasUnsentAnswers)
        server.failure = GameException(null, "Offline")
        play.next()
        repeat(9) {
            play.choose(1)
            play.next()
        }
        // On their way, so leaving loses nothing.
        assertFalse(play.session.hasUnsentAnswers)
        runCurrent()
        assertEquals(TriviaContent.SendFailed("Offline"), content(play))
        assertTrue(play.session.hasUnsentAnswers)
        server.failure = null
        play.retry()
        play.retry()
        runCurrent()
        assertEquals(List(2) { List(10) { 1 } }, server.sent)
        assertEquals("You got 10 out of 10", (content(play) as TriviaContent.Results).own)
    }

    @Test
    fun answersAreCountedWhenTheScreenIsClosedMeanwhile() = runTest {
        val play = started()
        server.gate = CompletableDeferred()
        answerAll(play)
        play.stop()
        server.gate!!.complete(Unit)
        runCurrent()
        assertEquals(8, server.picks!!.count { it == 1 })
        assertEquals(Phase.RESULTS, play.session.phase)
    }

    @Test
    fun comingBackShowsTheOwnAnswers() = runTest {
        server.picks = List(10) { 1 }
        server.game.value = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        val play = open()
        assertEquals("You got 10 out of 10", (content(play) as TriviaContent.Results).own)
        assertEquals(1, server.joins)
    }

    @Test
    fun resultsShowWithoutTheOwnAnswersWhenThoseCannotBeLoaded() = runTest {
        server.picks = List(10) { 1 }
        server.game.value = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        server.failure = GameException(null, "Offline")
        val results = content(open()) as TriviaContent.Results
        assertNull(results.own)
        assertNull(results.answers.first().isRight)
        assertEquals("B", results.answers.first().rightChoice)
    }

    @Test
    fun fullGame() = runTest {
        server.failure = GameException(Reason.FULL)
        val play = started()
        assertEquals("This game is full.", (content(play) as TriviaContent.Ready).problem)
        server.game.value = ChatGame(playerIds = List(16) { "p$it" })
        runCurrent()
        assertFalse((content(play) as TriviaContent.Ready).canPlay)
    }

    @Test
    fun gameEndsOrIsDeletedMeanwhile() = runTest {
        val late = started()
        server.failure = GameException(Reason.ENDED)
        server.game.value = server.game.value.copy(isFinished = true)
        answerAll(late)
        val results = content(late) as TriviaContent.Results
        assertEquals("This game has ended, so your answers weren't counted.", results.notice)
        assertNull(results.own)
        assertEquals("Ben won Trivia with 6 out of 10", results.status)

        server.failure = null
        val deleted = started()
        server.failure = GameException(Reason.DELETED)
        answerAll(deleted)
        assertEquals(TriviaContent.Message("This game was deleted."), content(deleted))
        assertFalse(deleted.session.hasUnsentAnswers)
    }

    @Test
    fun resultsSayTheSameAsTheNotification() {
        fun text(vararg scores: Pair<String, Int>) =
            TriviaTexts.result(TriviaTexts.scores(scores.map { it.first }, scores.toMap(), names::get))
        // The same as in firebase/functions/test/games.test.ts.
        assertEquals("Ann won Trivia with 8 out of 10", text("ben" to 6, "ann" to 8))
        assertEquals("Ann and Ben tied at Trivia with 8 out of 10", text("ann" to 8, "ben" to 8))
        assertEquals("Ann, Ben and Cat tied at Trivia with 8 out of 10", text("ann" to 8, "ben" to 8, "cat" to 8))
        assertEquals("Someone won Trivia with 0 out of 10", text("dan" to 0))
        assertEquals("Nobody played this game", text())
    }

    @Test
    fun cardInEveryState() {
        fun card(game: ChatGame?, scores: Map<String, Int>? = null) =
            GameCardState.of(Hard, FollowedGame(game, scores?.let { TriviaResults(answered, it) }), "ann", names::get)
        assertEquals(GameCardState("Loading…"), card(null))
        assertEquals(GameCardState("Nobody has played yet", action = "Play"), card(ChatGame()))
        // Left halfway: it starts again at the first question.
        assertEquals("Play", card(ChatGame(playerIds = listOf("ann"))).action)
        val waiting = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        assertEquals(
            GameCardState("1 person has played. Waiting for the others.", action = "See Results"),
            card(waiting, mapOf("ann" to 8)),
        )
        val finished = ChatGame(true, listOf("ann", "ben"), listOf("ann", "ben"))
        assertEquals(GameCardState("This game has ended", action = "See Results"), card(finished))
        val ended = card(finished, mapOf("ann" to 6, "ben" to 8))
        assertEquals("Ben won Trivia with 8 out of 10", ended.status)
        assertEquals(listOf("Ben" to "8", "Ann" to "6"), ended.scores.map { it.name to it.points })
        assertEquals("Ben, 8 out of 10, winner", ended.scores.first().spoken)
    }

    @Test
    fun answersAndScoresStayHiddenUntilPlayed() {
        val open = ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben"))
        val leaked = FollowedGame(open, TriviaResults(answered, mapOf("ben" to 6)))
        assertTrue(TriviaContent.of(TriviaSession(), leaked, "ann", names::get) is TriviaContent.Ready)
        assertTrue(GameCardState.of(Hard, leaked, "ann", names::get).scores.isEmpty())
    }
}
