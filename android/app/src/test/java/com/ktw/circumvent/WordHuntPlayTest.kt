package com.ktw.circumvent

import com.ktw.circumvent.data.DraftStorage
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.HuntDictionary
import com.ktw.circumvent.data.HuntWords
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.WordHunt
import com.ktw.circumvent.model.WordHuntEntry
import com.ktw.circumvent.model.WordHuntResults
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.HuntVerdict
import com.ktw.circumvent.ui.WordHuntContent
import com.ktw.circumvent.ui.WordHuntPlay
import com.ktw.circumvent.ui.WordHuntSession.Phase
import com.ktw.circumvent.ui.WordHuntTexts
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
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

private class HuntStorage : DraftStorage {
    val entries = mutableMapOf<String, String>()
    override fun keys() = entries.keys.toSet()
    override fun get(key: String) = entries[key]
    override fun set(key: String, value: String?) {
        if (value == null) entries.remove(key) else entries[key] = value
    }
}

/** A server with the first example grid, played by "ann". */
private class FakeHunt : FakeGameSource() {
    val example = HuntExamples.all.first()
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), playedIds = listOf("ben")))
    var msLeft = 90_000L
    var joins = 0
    val sent = mutableListOf<Pair<List<String>, Int>>()
    var failure: GameException? = null

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override fun observeResults(chatId: String, gameId: String): Flow<Reading<GameResults?>> =
        game.map { Reading.Value(result().results, fromCache = false) }

    private fun result() = WordHuntEntry.Played(
        score = 2200,
        words = listOf("star", "tequila"),
        results = WordHuntResults(mapOf("ben" to 500, "ann" to 2200), mapOf("ben" to "rate", "ann" to "tequila")),
        isFinished = game.value.isFinished,
    )

    override suspend fun joinWordHunt(chatId: String, gameId: String): WordHuntEntry {
        joins++
        failure?.let { throw it }
        if ("ann" in game.value.playedIds) return result()
        game.value = game.value.let { it.copy(playerIds = (it.playerIds + "ann").distinct()) }
        return WordHuntEntry.Start(example.grid, msLeft)
    }

    override suspend fun submitWords(chatId: String, gameId: String, words: List<String>, score: Int): WordHuntEntry.Played {
        sent += words to score
        failure?.let { throw it }
        game.value = game.value.let { it.copy(playedIds = it.playedIds + "ann") }
        return result()
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class WordHuntPlayTest {
    private val server = FakeHunt()
    private val storage = HuntStorage()
    private val star = listOf(0, 1, 2, 3)
    private val tequila = listOf(1, 4, 9, 6, 5, 2)

    private fun TestScope.games() = ChatGames(
        "chat1", "ann", backgroundScope, server, huntWords = { HuntWords(storage) }, huntDictionary = { slowDictionary },
    )

    /** Takes a second, as on a slow phone. */
    private val slowDictionary = HuntDictionary {
        delay(1000)
        server.example.words.toSet()
    }

    private fun TestScope.open(today: TodaysGame? = null): WordHuntPlay = WordHuntPlay(
        "game1", games(), HuntWords(storage), slowDictionary, clock = { currentTime }, today = today,
    ).also { runCurrent() }

    private fun content(play: WordHuntPlay) = WordHuntContent.of(play.session, play.followed.value, "ann") { it }

    private fun TestScope.start(play: WordHuntPlay) {
        play.play()
        runCurrent()
        pass(1000)
    }

    private fun TestScope.pass(millis: Long) {
        advanceTimeBy(millis)
        runCurrent()
    }

    @Test
    fun aWholeGame() = runTest {
        val play = open()
        assertEquals(0, server.joins)
        assertTrue((content(play) as WordHuntContent.Ready).canPlay)
        play.play()
        runCurrent()
        assertEquals(WordHuntContent.Loading, content(play))
        pass(1000)
        // Reading the dictionary cost no time.
        assertEquals(90, (content(play) as WordHuntContent.Board).secondsLeft)
        play.enter(star)
        assertEquals(HuntVerdict.FOUND, play.session.attempt?.verdict)
        play.enter(star)
        assertEquals(HuntVerdict.REPEATED, play.session.attempt?.verdict)
        play.enter(listOf(0, 1))
        assertEquals(HuntVerdict.TOO_SHORT, play.session.attempt?.verdict)
        play.enter(listOf(0, 1, 5))
        assertEquals("STL — not in the word list", WordHuntTexts.attempt(play.session.attempt!!))
        val tries = play.session.attempt!!.number
        play.enter(listOf(0))
        assertEquals(tries, play.session.attempt!!.number)
        pass(1000)
        assertEquals(89, play.session.secondsLeft)
        pass(88_999)
        assertEquals(1, play.session.secondsLeft)
        assertTrue(server.sent.isEmpty())
        pass(1)
        assertEquals(listOf(listOf("star") to 400), server.sent)
        // Too late.
        play.enter(tequila)
        val results = content(play) as WordHuntContent.Results
        assertEquals("You scored 2,200 points with 2 words", results.own)
        assertEquals(listOf("tequila", "star"), results.words)
        assertEquals(listOf("Longest word: TEQUILA", "Longest word: RATE"), results.scores.map { it.detail })
        assertFalse(results.scores.any { it.isWinner })
        assertTrue(storage.entries.isEmpty())
    }

    @Test
    fun theTimeRunsOnWhileTheScreenIsClosed() = runTest {
        val play = open()
        start(play)
        play.enter(star)
        play.stop()
        assertTrue(play.isRunning)
        pass(90_000)
        assertEquals(1, server.sent.size)
        assertFalse(play.isRunning)
    }

    @Test
    fun openingAgainGoesOnWithTheSameGame() = runTest {
        val games = games()
        val play = games.open("game1", GameKind.WordHuntGame) as WordHuntPlay
        runCurrent()
        // Nothing has begun, so this one is of no use any more.
        play.stop()
        val again = games.open("game1", GameKind.WordHuntGame) as WordHuntPlay
        assertNotSame(play, again)
        again.play()
        again.stop()
        assertSame(again, games.open("game1", GameKind.WordHuntGame))
        assertNotSame(again, games.open("game2", GameKind.WordHuntGame))
    }

    @Test
    fun goesOnAfterTheAppWasClosed() = runTest {
        storage.entries["ann/game1"] = "star"
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.msLeft = 30_500
        val play = open()
        pass(1000)
        assertEquals(31, play.session.secondsLeft)
        assertEquals(listOf("star"), play.session.words)
        pass(500)
        assertEquals(30, play.session.secondsLeft)
    }

    @Test
    fun sendsWhatWasFoundWhenTheTimeIsUpMeanwhile() = runTest {
        storage.entries["ann/game1"] = "star"
        server.game.value = ChatGame(playerIds = listOf("ann"))
        server.msLeft = 0
        val play = open()
        pass(1000)
        assertEquals(listOf(listOf("star") to 400), server.sent)
        assertEquals(Phase.RESULTS, play.session.phase)
    }

    @Test
    fun wordsThatWereNotSentAreSentAgain() = runTest {
        val play = open()
        start(play)
        play.enter(star)
        server.failure = GameException(null, "Offline")
        pass(90_000)
        assertEquals(WordHuntContent.SendFailed("Offline"), content(play))
        assertEquals("star", storage.entries["ann/game1"])
        server.failure = null
        play.retry()
        runCurrent()
        assertEquals(listOf("star") to 400, server.sent.last())
        assertEquals(Phase.RESULTS, play.session.phase)
    }

    @Test
    fun theGameEndsOrIsDeletedMeanwhile() = runTest {
        val play = open()
        start(play)
        play.enter(star)
        server.failure = GameException(Reason.ENDED)
        pass(90_000)
        assertEquals(Phase.RESULTS, play.session.phase)
        assertTrue(play.session.notice!!.startsWith("This game ended before your words"))
        assertTrue(storage.entries.isEmpty())

        server.failure = GameException(Reason.DELETED)
        val deleted = open()
        assertEquals(WordHuntContent.Message("This game was deleted."), content(deleted))
        assertFalse(deleted.isRunning)
    }

    @Test
    fun todaysGame() = runTest {
        assertEquals("Today's Word Hunt is already in this chat.", (content(open(TodaysGame.STARTED)) as WordHuntContent.Ready).notice)
        server.game.value = ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"))
        val results = content(open(TodaysGame.PLAYED)) as WordHuntContent.Results
        assertEquals("Today's Word Hunt is already played — come back tomorrow.", results.notice)
    }

    @Test
    fun card() {
        fun card(game: ChatGame, results: GameResults? = null) =
            GameCardState.of(GameKind.WordHuntGame, FollowedGame(game, results), "ann") { it.replaceFirstChar(Char::uppercase) }
        val scores = WordHuntResults(mapOf("ann" to 4200, "ben" to 0), mapOf("ann" to "tequila"))
        assertEquals("Continue", card(ChatGame(playerIds = listOf("ann"))).action)
        // No scores or words before the game has ended.
        val waiting = card(ChatGame(playerIds = listOf("ann", "ben"), playedIds = listOf("ann")), scores)
        assertTrue(waiting.scores.isEmpty())
        val ended = card(ChatGame(isFinished = true, playedIds = listOf("ben", "ann")), scores)
        assertEquals(GameContract.wordHunt("resultTexts")["one"], ended.status)
        assertEquals(listOf("4,200", "0"), ended.scores.map { it.points })
        assertEquals("Longest word: TEQUILA", ended.scores.first().detail)
        assertNull(ended.scores.last().detail)
        assertEquals("Ann, 4,200 points, longest word tequila, winner", ended.scores.first().spoken)
    }

    @Test
    fun texts() {
        val texts = GameContract.wordHunt("resultTexts")
        fun result(score: Int, vararg names: String) = WordHuntTexts.result(
            WordHuntTexts.scores(names.toList(), WordHuntResults(names.associateWith { score }, emptyMap())) { it },
        )
        assertEquals(texts["two"], result(4200, "Ann", "Ben"))
        assertEquals(texts["three"], result(900, "Ann", "Ben", "Cat"))
        assertEquals("Nobody played this game", result(0))
        assertEquals(listOf("1:30", "0:09"), listOf(WordHunt.SECONDS, 9).map(WordHuntTexts::time))
        assertEquals("1 word", WordHuntTexts.words(1))
    }
}
