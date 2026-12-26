package com.ktw.circumvent

import androidx.compose.runtime.snapshots.Snapshot
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GameMapper
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.BombAction
import com.ktw.circumvent.model.BombEvent
import com.ktw.circumvent.model.BombProblem
import com.ktw.circumvent.model.BombReply
import com.ktw.circumvent.model.BombState
import com.ktw.circumvent.model.BombTurn
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.ServerClock
import com.ktw.circumvent.model.StartedGame
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.WordBombContent
import com.ktw.circumvent.ui.WordBombContent.Role
import com.ktw.circumvent.ui.WordBombPlay
import com.ktw.circumvent.ui.WordBombSession
import com.ktw.circumvent.ui.wordBombSounds
import com.ktw.circumvent.util.GameSound
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private val NAMES = mapOf("ann" to "Ann", "ben" to "Ben", "cat" to "Cat")

class WordBombMapperTest {
    private fun bombOf(key: String): BombState =
        GameMapper.game(GameContract.bomb("newGame") + ("bomb" to GameContract.bomb(key)))!!.bomb!!

    @Test
    fun requestsAndReplies() {
        assertEquals(GameContract.bomb("startGame", "request"), GameMapper.startRequest("chat1", GameKind.WordBombGame))
        assertEquals(StartedGame("game1", TodaysGame.STARTED), GameMapper.started(GameContract.bomb("startGame", "replyWhenStarted")))
        val actions = listOf(BombAction.Join, BombAction.Leave, BombAction.Start, BombAction.Word(1, "station"), BombAction.Boom(1))
        actions.forEach {
            assertEquals(GameContract.bomb("playWordBomb", it.wire), GameMapper.bombRequest("chat1", "game1", it))
        }
        assertEquals(BombReply(1767268800000), GameMapper.bombReply(GameContract.bomb("playWordBomb", "reply")))
        assertEquals(
            BombReply(1767268800000, BombProblem.NOT_A_WORD),
            GameMapper.bombReply(GameContract.bomb("playWordBomb", "replyWithProblem")),
        )
        assertNull(GameMapper.bombReply(null))
        assertEquals(GameContract.bomb()["problems"], BombProblem.entries.map { it.wire })
        val refusal = GameException.of("FAILED_PRECONDITION", mapOf("reason" to "needsPlayers"), "")
        assertEquals(GameContract.bomb("refusals")["needsPlayers"], refusal.message)
    }

    @Test
    fun theGameAndItsCard() {
        assertEquals(GameKind.WordBombGame, GameMapper.cardKind(GameContract.bomb("card", "game")))
        val game = GameMapper.game(GameContract.bomb("newGame"))!!
        assertEquals(ChatGame(bomb = BombState()), game)
        // It has no results, so nothing listens for them.
        assertFalse(FollowedGame(game.copy(isFinished = true, playedIds = listOf("ann"))).canReadResults("ann"))
        assertNull(GameMapper.game(GameContract.bomb("newGame") - "bomb"))

        val word = bombOf("afterAWord")
        assertEquals(BombTurn("ben", "er", 1767268805300, 1767268819900), word.now)
        assertEquals(BombEvent.Found("ann", "station"), word.last)
        assertEquals(BombEvent.Boom("ben", "er"), bombOf("afterABoom").last)
        assertEquals(BombState(circle = listOf("ann", "ben"), host = "ann"), bombOf("inTheLobby"))
        assertNull(word.host)
        val over = bombOf("afterTheRound")
        assertNull(over.now)
        assertEquals(listOf("ann", mapOf("ann" to 1), listOf("ann", "cat")), listOf(over.winner, over.wins, over.circle))
    }

    @Test
    fun theFastestReplyTellsTheTime() {
        var phone = 1_000L
        val clock = ServerClock({ phone }, guess = 50_000)
        assertEquals(50_000L, clock.now())
        phone += 2_000
        clock.learn(serverNow = 90_000, askedAt = 1_000)
        assertEquals(91_000L, clock.now())
        phone += 100
        clock.learn(serverNow = 90_500, askedAt = 3_000)
        assertEquals(90_550L, clock.now())
        // Slower than the last one.
        phone += 5_000
        clock.learn(serverNow = 0, askedAt = 3_100)
        assertEquals(95_550L, clock.now())
    }
}

class WordBombContentTest {
    private val turn = BombTurn("ben", "er", 0, 10_000)
    private val round = BombState(
        round = 2, circle = listOf("ann", "ben", "cat"), players = listOf("ann", "ben"), lives = mapOf("ann" to 3, "ben" to 1),
        turn = 5, now = turn, last = BombEvent.Found("ann", "station"), wins = mapOf("ann" to 1),
    )

    private fun content(bomb: BombState, uid: String = "ann", session: WordBombSession = WordBombSession(), isFinished: Boolean = false) =
        WordBombContent.of(session, FollowedGame(ChatGame(isFinished, NAMES.keys.toList(), listOf("ann", "ben"), bomb)), uid, NAMES::get)

    private fun card(bomb: BombState, uid: String = "ann", isFinished: Boolean = false) = GameCardState.of(
        GameKind.WordBombGame, FollowedGame(ChatGame(isFinished, NAMES.keys.toList(), listOf("ann", "ben"), bomb)), uid, NAMES::get,
    )

    @Test
    fun everyoneSeesTheRoundTheirWay() {
        val ann = content(round) as WordBombContent.Round
        assertEquals(listOf(Role.PLAYING, "Ben has the bomb", "You: STATION", null), listOf(ann.role, ann.headline, ann.event, ann.hint))
        assertEquals(listOf("You, 3 lives left", "Ben, 1 life left, has the bomb"), ann.players.map { it.spoken })
        val ben = content(round, "ben") as WordBombContent.Round
        assertEquals(listOf(Role.HAS_BOMB, "Your turn!", "Ann: STATION"), listOf(ben.role, ben.headline, ben.event))
        val cat = content(round, "cat") as WordBombContent.Round
        assertEquals(listOf(Role.WATCHING, "You're watching. You're in when the next round starts."), listOf(cat.role, cat.hint))
    }

    @Test
    fun aBangSaysWhoItHit() {
        val hit = round.copy(last = BombEvent.Boom("ben", "tr"))
        assertEquals("Boom! Ben lost a life", (content(hit) as WordBombContent.Round).event)
        val out = hit.copy(lives = mapOf("ann" to 3, "ben" to 0), now = turn.copy(uid = "ann"))
        assertEquals("Boom! Ben is out", (content(out) as WordBombContent.Round).event)
        val ben = content(out, "ben") as WordBombContent.Round
        assertEquals("Boom! You're out" to "You're out. You're back in when the next round starts.", ben.event to ben.hint)
        assertTrue(ben.moment.isBoom)
    }

    @Test
    fun betweenRounds() {
        val first = content(BombState(circle = listOf("ann"))) as WordBombContent.Waiting
        assertEquals(listOf(null, "Start Round 1", false, true), listOf(first.headline, first.action, first.canStart, first.isFirst))
        assertEquals("Waiting for someone else to open the game…", first.hint)
        val next = content(round.copy(now = null, winner = "ann")) as WordBombContent.Waiting
        assertEquals(listOf("You won round 2!", "Start Round 3", true, null), listOf(next.headline, next.action, next.canStart, next.hint))
        assertEquals(listOf("Ann" to "1", "Ben" to "0"), next.scores.map { it.name to it.points })
        assertFalse((content(round.copy(now = null), "eve") as WordBombContent.Waiting).canStart)
    }

    @Test
    fun theHostStartsTheFirstRound() {
        fun waiting(uid: String, vararg circle: String) =
            content(BombState(circle = circle.toList(), host = "ann"), uid) as WordBombContent.Waiting
        waiting("ann", "ann").let {
            assertEquals(listOf("Play", false, "Waiting for someone else to open the game…"), listOf(it.action, it.canStart, it.hint))
        }
        waiting("ann", "ann", "ben").let {
            assertEquals(listOf("Play", true, "Tap Play when everyone is here."), listOf(it.action, it.canStart, it.hint))
            assertEquals(listOf("You", "Ben"), it.players.map { player -> player.name })
        }
        waiting("ben", "ann", "ben").let {
            assertEquals(listOf(null, false, "Waiting for Ann to start…"), listOf(it.action, it.canStart, it.hint))
        }
    }

    @Test
    fun theEnd() {
        val ended = content(round.copy(now = null), isFinished = true) as WordBombContent.Ended
        assertEquals("Ann won Word Fuse with 1 round", ended.status)
        val tie = content(round.copy(now = null, wins = mapOf("ann" to 2, "ben" to 2)), isFinished = true) as WordBombContent.Ended
        assertEquals("Ann and Ben tied at Word Fuse with 2 rounds", tie.status)
        assertEquals(WordBombContent.Message(Reason.DELETED.text), content(round, session = WordBombSession(isDeleted = true)))
    }

    @Test
    fun theCardIsLive() {
        assertEquals(GameCardState("Round 2: Ben has the bomb with ER", action = "Join"), card(round))
        assertEquals("Watch", card(round, "cat").action)
        assertEquals("Round 2: You have the bomb with ER", card(round, "ben").status)
        assertEquals(GameCardState("Nobody is waiting to play yet", action = "Join"), card(BombState()))
        assertEquals("1 person is ready to play", card(BombState(circle = listOf("ann"))).status)
        assertEquals("Ben won round 2. 3 people are ready to play", card(round.copy(now = null, winner = "ben")).status)
        val ended = card(round.copy(now = null), isFinished = true)
        assertEquals(listOf("Ann won Word Fuse with 1 round", "See Results", 2), listOf(ended.status, ended.action, ended.scores.size))
    }
}

/** A server whose clock is a day ahead of the phone's. */
private const val SERVER_AHEAD = 86_400_000L

private class FakeBomb(private val phone: () -> Long) : FakeGameSource() {
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ben"), bomb = BombState(circle = listOf("ben"))))
    val asked = mutableListOf<Pair<BombAction, Long>>()
    var failure: GameException? = null
    var problem: BombProblem? = null
    var delayMs = 0L
    val actions get() = asked.map { it.first }

    fun change(edit: (BombState) -> BombState) = game.update { it.copy(bomb = edit(it.bomb!!)) }

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> =
        game.map { Reading.Value(it, fromCache = false) }

    override suspend fun playBomb(chatId: String, gameId: String, action: BombAction): BombReply {
        asked += action to phone()
        delay(delayMs)
        failure?.let { throw it }
        when (action) {
            BombAction.Join -> change { it.copy(circle = (it.circle + "ann").distinct()) }
            BombAction.Leave -> change { it.copy(circle = it.circle - "ann") }
            else -> Unit
        }
        return BombReply(phone() + SERVER_AHEAD, problem)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class WordBombPlayTest {
    private fun TestScope.open(server: FakeBomb): WordBombPlay {
        val games = ChatGames("chat1", "ann", backgroundScope, server)
        return (games.open("game1", GameKind.WordBombGame) as WordBombPlay).also { it.stop() }
            .let { WordBombPlay("game1", games, clock = { currentTime }, phoneTime = 0) }
    }

    private fun TestScope.server() = FakeBomb { currentTime }

    /** A fuse of 10 seconds from now. */
    private fun TestScope.burning(uid: String, turn: Int = 1) = { bomb: BombState ->
        val now = currentTime + SERVER_AHEAD
        bomb.copy(
            round = 1, turn = turn, now = BombTurn(uid, "st", now, now + 10_000),
            players = listOf("ann", "ben"), lives = mapOf("ann" to 3, "ben" to 3), usedWords = listOf("stone"),
        )
    }

    @Test
    fun havingItOpenIsWhatCounts() = runTest {
        val server = server()
        val play = open(server)
        runCurrent()
        assertEquals(emptyList<BombAction>(), server.actions)
        play.setHere(true)
        runCurrent()
        assertEquals(listOf<BombAction>(BombAction.Join), server.actions)
        assertEquals(currentTime + SERVER_AHEAD, play.now())
        play.setHere(false)
        play.setHere(true)
        play.setHere(false)
        runCurrent()
        // Only how it ended up.
        assertEquals(listOf(BombAction.Join, BombAction.Leave), server.actions.distinct())
        assertEquals(listOf("ben"), server.game.value.bomb!!.circle)
        play.setHere(true)
        runCurrent()
        play.stop()
        runCurrent()
        assertEquals(BombAction.Leave, server.actions.last())
    }

    @Test
    fun joinsAgainAfterBeingTakenOut() = runTest {
        val server = server()
        open(server).setHere(true)
        runCurrent()
        server.change { it.copy(circle = listOf("ben"), turn = 9) }
        runCurrent()
        assertEquals(2, server.actions.count { it == BombAction.Join })
        assertTrue("ann" in server.game.value.bomb!!.circle)
    }

    @Test
    fun aFullGameIsAskedOnlyOnce() = runTest {
        val server = server().apply { failure = GameException(Reason.FULL) }
        val play = open(server)
        play.setHere(true)
        runCurrent()
        server.change { it.copy(turn = 5) }
        runCurrent()
        assertEquals(1, server.asked.size)
    }

    @Test
    fun joinsOnceThereIsAConnection() = runTest {
        val server = server().apply { failure = GameException(null, "Offline") }
        val play = open(server)
        play.setHere(true)
        advanceTimeBy(2_000)
        assertEquals("Offline" to 2, play.session.problem to server.asked.size)
        server.failure = null
        advanceTimeBy(1_500)
        assertNull(play.session.problem)
        assertTrue("ann" in server.game.value.bomb!!.circle)
        advanceTimeBy(1_000)
        assertEquals(3, server.asked.size)
    }

    @Test
    fun saysItIsThereUntilTheFirstRound() = runTest {
        val server = server()
        val play = open(server)
        play.setHere(true)
        advanceTimeBy(30_100)
        assertEquals(List(3) { BombAction.Join }, server.actions)
        server.change(burning("ben"))
        advanceTimeBy(9_000)
        server.change { it.copy(now = null, turn = 2) }
        advanceTimeBy(60_000)
        assertEquals(3, server.asked.size)
        play.setHere(false)
        advanceTimeBy(60_000)
        assertEquals(BombAction.Leave, server.actions.last())
        assertEquals(4, server.asked.size)
    }

    @Test
    fun aSlowFirstReplyIsFollowedByAnother() = runTest {
        val server = server().apply { delayMs = 3_000 }
        open(server).setHere(true)
        advanceTimeBy(10_000)
        assertEquals(listOf<BombAction>(BombAction.Join, BombAction.Join), server.actions)
    }

    @Test
    fun saysWhenTheFuseHasBurnedDown() = runTest {
        val server = server()
        val play = open(server)
        play.setHere(true)
        runCurrent()
        server.change(burning("ann"))
        advanceTimeBy(10_999)
        assertEquals(listOf<BombAction>(BombAction.Join), server.actions)
        advanceTimeBy(2)
        assertEquals(BombAction.Boom(1) to 11_000L, server.asked.last())
        // The reply said nothing changed, so again until it does.
        advanceTimeBy(1_600)
        assertEquals(2, server.actions.count { it is BombAction.Boom })
        server.change(burning("ben", turn = 2))
        advanceTimeBy(9_000)
        play.setHere(false)
        advanceTimeBy(60_000)
        assertEquals(2, server.actions.count { it is BombAction.Boom })
    }

    @Test
    fun sendsAWordOnlyInTurn() = runTest {
        val server = server()
        val play = open(server)
        play.setHere(true)
        runCurrent()
        server.change(burning("ben"))
        runCurrent()
        play.type("station")
        play.send()
        runCurrent()
        assertEquals(1, server.asked.size)

        server.change(burning("ann", turn = 2))
        runCurrent()
        assertEquals("", play.session.typed)
        play.type("winter")
        play.send()
        assertEquals("WINTER doesn't have ST in it", play.session.problem)
        play.type("Stone")
        play.send()
        assertEquals("STONE was already used this round", play.session.problem)
        assertEquals(2, play.session.refusals)
        runCurrent()
        assertEquals(1, server.asked.size)

        server.problem = BombProblem.NOT_A_WORD
        play.type(" Stzz ")
        play.send()
        play.send()
        runCurrent()
        assertEquals(listOf<BombAction>(BombAction.Word(2, "stzz")), server.actions.drop(1))
        assertEquals("STZZ isn't in the word list" to false, play.session.problem to play.session.isSending)

        server.problem = null
        play.type("station")
        play.send()
        runCurrent()
        assertTrue(play.session.isSending)
        server.change(burning("ben", turn = 3))
        runCurrent()
        assertEquals("" to false, play.session.typed to play.session.isSending)
    }

    @Test
    fun startsARoundOnce() = runTest {
        val server = server().apply { delayMs = 100 }
        val play = open(server)
        play.setHere(true)
        advanceTimeBy(200)
        play.start()
        play.start()
        advanceTimeBy(200)
        assertEquals(1, server.actions.count { it == BombAction.Start })
        assertFalse(play.session.isStarting)
        server.failure = GameException(Reason.NEEDS_PLAYERS)
        play.start()
        advanceTimeBy(200)
        assertEquals(Reason.NEEDS_PLAYERS.text, play.session.problem)
        server.failure = GameException(Reason.DELETED)
        play.start()
        advanceTimeBy(200)
        assertTrue(play.session.isDeleted)
    }

    @Test
    fun soundsFollowTheGame() = runTest {
        val server = server()
        val play = open(server)
        play.setHere(true)
        runCurrent()
        val heard = mutableListOf<Pair<GameSound, Long>>()
        val listening = backgroundScope.launch { wordBombSounds(play) { heard += it to currentTime } }
        runCurrent()
        assertEquals(emptyList<Any>(), heard)
        server.change(burning("ann"))
        advanceTimeBy(10_900)
        assertEquals(listOf(GameSound.ROUND_START to 0L, GameSound.TICK to 0L, GameSound.TICK to 1_000L), heard.take(3))
        val ticks = heard.drop(1)
        assertTrue(ticks.last().first == GameSound.HURRY_TICK && ticks.last().second < 10_000)
        val gaps = ticks.zipWithNext { one, next -> next.second - one.second }
        assertEquals(gaps.sortedDescending(), gaps)

        heard.clear()
        play.type("winter")
        play.send()
        Snapshot.sendApplyNotifications()
        runCurrent()
        assertEquals(listOf(GameSound.REJECT), heard.map { it.first })

        heard.clear()
        val now = currentTime
        server.change { it.copy(turn = 2, now = null, last = BombEvent.Boom("ann", "st"), winner = "ben") }
        advanceTimeBy(5_000)
        assertEquals(listOf(GameSound.BOOM to now, GameSound.WIN to now + 800), heard)

        heard.clear()
        listening.cancel()
        server.change(burning("ben", turn = 3))
        advanceTimeBy(3_000)
        assertEquals(emptyList<Any>(), heard)
        play.stop()
    }
}
