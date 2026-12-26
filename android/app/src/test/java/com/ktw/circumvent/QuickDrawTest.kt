package com.ktw.circumvent

import androidx.compose.runtime.snapshots.Snapshot
import com.google.firebase.Timestamp
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.GameMapper
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.DrawColor
import com.ktw.circumvent.model.DrawLive
import com.ktw.circumvent.model.DrawLobby
import com.ktw.circumvent.model.DrawLive.Phase
import com.ktw.circumvent.model.DrawReply
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GuessDraft
import com.ktw.circumvent.model.QuickDraw
import com.ktw.circumvent.model.QuickDrawResults
import com.ktw.circumvent.model.StartedGame
import com.ktw.circumvent.model.StrokePart
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.WrongGuess
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameCardState
import com.ktw.circumvent.ui.GuessPill
import com.ktw.circumvent.ui.LobbyPerson
import com.ktw.circumvent.ui.QuickDrawContent
import com.ktw.circumvent.ui.QuickDrawPlay
import com.ktw.circumvent.ui.QuickDrawTexts
import com.ktw.circumvent.ui.quickDrawSounds
import com.ktw.circumvent.util.GameSound
import java.util.Date
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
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

/** What the server's clock says when the phone's is at 0. */
private const val AHEAD = 5_000_000L

/** A server for "ann", with the round in [game]. */
private class FakeQuickDraw(private val now: () -> Long) : FakeGameSource() {
    val game = MutableStateFlow(ChatGame(playerIds = listOf("ann", "ben"), playedIds = listOf("ann", "ben"), live = waiting))
    val strokes = MutableStateFlow<List<StrokePart>>(emptyList())
    val guesses = MutableStateFlow<List<WrongGuess>>(emptyList())
    val calls = mutableListOf<String>()
    val sent = mutableListOf<StrokePart>()
    val erased = mutableListOf<StrokePart>()
    val watching = mutableListOf<Boolean>()
    val typing = MutableStateFlow<List<GuessDraft>>(emptyList())
    val drafts = mutableListOf<String?>()
    var draftsAsked = 0
    var word: String? = null
    var isRight = false
    var failure: GameException? = null
    var latency = 0L

    override fun observeGame(chatId: String, gameId: String): Flow<Reading<ChatGame?>> = game.map { Reading.Value(it, false) }
    override fun observeStrokes(chatId: String, gameId: String, round: Int) =
        strokes.map { all -> Reading.Value(all.filter { it.round == round }, false) }
    override fun observeWrongGuesses(chatId: String, gameId: String, round: Int) = guesses.map { Reading.Value(it, false) }

    override fun observeDrafts(chatId: String, gameId: String, round: Int): Flow<Reading<List<GuessDraft>>> {
        draftsAsked++
        return typing.map { Reading.Value(it, false) }
    }
    override fun setDraft(chatId: String, gameId: String, uid: String, round: Int, text: String?) { drafts += text }

    private suspend fun reply(call: String, isCorrect: Boolean? = null): DrawReply {
        calls += call
        delay(latency)
        failure?.let { throw it }
        val live = game.value.live!!
        val time = now()
        delay(latency)
        return DrawReply(time, live.round, word.takeIf { live.isDrawnBy("ann") }, isCorrect)
    }

    override suspend fun joinQuickDraw(chatId: String, gameId: String) = reply("join")
    override suspend fun nextQuickDraw(chatId: String, gameId: String) = reply("next")
    override suspend fun startQuickDraw(chatId: String, gameId: String) = reply("start")
    override suspend fun leaveQuickDraw(chatId: String, gameId: String) = reply("leave")
    override suspend fun guessDrawing(chatId: String, gameId: String, round: Int, guess: String) = reply("$round $guess", isRight)
    override fun sendStroke(chatId: String, gameId: String, part: StrokePart) { sent += part }
    override fun eraseStrokes(chatId: String, gameId: String, parts: List<StrokePart>) { erased += parts }
    override fun setWatching(chatId: String, gameId: String, uid: String, isWatching: Boolean) { watching += isWatching }

    fun show(live: DrawLive) { game.value = game.value.copy(live = live) }

    fun draw(drawer: String, round: Int = 1, msLeft: Long = 47_000) =
        show(DrawLive(Phase.DRAWING, round, 10, drawerId = drawer, endsAt = now() + msLeft, lengths = listOf(3, 3)))

    companion object {
        val waiting = DrawLive(Phase.WAITING, 0, 10)
    }
}

class QuickDrawMapperTest {
    /** Firestore gives times as its own type. */
    private fun stored(vararg path: String): Map<String, Any?> = GameContract.quickDraw(*path).let { fields ->
        val live = (fields["live"] as Map<*, *>)
        fields + ("live" to if ("endsAt" in live) live + ("endsAt" to Timestamp(Date(1_767_268_800_000))) else live)
    }

    @Test
    fun requestsAndReplies() {
        assertEquals(GameContract.quickDraw("startGame", "request"), GameMapper.startRequest("chat1", GameKind.QuickDrawGame))
        assertEquals(StartedGame("game1", TodaysGame.STARTED), GameMapper.started(GameContract.quickDraw("startGame", "replyWhenStarted")))
        assertEquals(GameContract.quickDraw("join", "request"), GameMapper.quickDrawRequest("chat1", "game1", "join"))
        for (action in listOf("next", "start", "leave")) {
            assertEquals(GameContract.quickDraw(action, "request"), GameMapper.quickDrawRequest("chat1", "game1", action))
        }
        assertEquals(GameContract.quickDraw("guess", "request"), GameMapper.drawGuessRequest("chat1", "game1", 3, "Hotdog"))
        val now = 1_767_268_800_000
        assertEquals(DrawReply(now, 3), GameMapper.drawReply(GameContract.quickDraw("join", "reply")))
        assertEquals(DrawReply(now, 3, "hot dog"), GameMapper.drawReply(GameContract.quickDraw("join", "replyToDrawer")))
        assertEquals(DrawReply(now, 3, isCorrect = true), GameMapper.drawReply(GameContract.quickDraw("guess", "replyWhenRight")))
        assertEquals(DrawReply(now, 3, isCorrect = false), GameMapper.drawReply(GameContract.quickDraw("guess", "replyWhenWrong")))
        assertEquals(DrawReply(now, 3), GameMapper.drawReply(GameContract.quickDraw("guess", "replyWhenOver")))
        assertNull(GameMapper.drawReply(mapOf("round" to 1)))
    }

    @Test
    fun documents() {
        assertEquals(DrawLive(Phase.WAITING, 0, 10), GameMapper.game(stored("newGame"))!!.live)
        assertEquals(
            DrawLive(Phase.WAITING, 0, 10, lobby = DrawLobby("ann", listOf("ann", "ben"))), GameMapper.game(stored("lobbyGame"))!!.live,
        )
        val drawing = DrawLive(
            Phase.DRAWING, 3, 10, mapOf("ann" to 130, "ben" to 80), "ben", 1_767_268_800_000, listOf(3, 3),
        )
        assertEquals(drawing, GameMapper.game(stored("drawingGame"))!!.live)
        val reveal = drawing.copy(
            phase = Phase.REVEAL, scores = mapOf("ann" to 230, "ben" to 120), word = "hot dog", winnerId = "ann",
            points = mapOf("ann" to 100, "ben" to 40),
        )
        assertEquals(reveal, GameMapper.game(stored("revealGame"))!!.live)
        assertTrue(GameMapper.game(stored("finishedGame"))!!.isFinished)
        assertNull(GameMapper.game(stored("newGame") - "live"))
        assertEquals(QuickDrawResults(mapOf("ann" to 620, "ben" to 410), 10), GameMapper.results(GameContract.quickDraw("results")))
        assertEquals(QuickDrawResults(emptyMap(), 0), GameMapper.results(GameContract.quickDraw("newResults")))
        assertEquals("sausage", GameMapper.wrongGuess("g", GameContract.quickDraw("wrongGuess"))?.text)
    }

    @Test
    fun strokes() {
        val data = GameContract.quickDraw("stroke", "data")
        val part = GameMapper.strokePart(data)!!
        assertEquals(GameContract.quickDraw("stroke")["id"], part.id)
        assertEquals(data, GameMapper.strokeFields(part))
        val draft = GameContract.quickDraw("draft", "data")
        assertEquals(draft, GameMapper.draftFields(3, "saus"))
        assertEquals(GuessDraft("ann", "saus"), GameMapper.guessDraft("ann", draft))
        for (wrong in listOf("points" to listOf(1), "points" to listOf(1, 2, 3), "points" to listOf(1, 1001), "points" to listOf("1", 2), "color" to "pink")) {
            assertNull(wrong.toString(), GameMapper.strokePart(data + wrong))
        }
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class QuickDrawPlayTest {
    private val server = { scope: TestScope -> FakeQuickDraw { AHEAD + scope.currentTime } }

    private fun TestScope.play(source: FakeQuickDraw) =
        QuickDrawPlay("game1", ChatGames("chat1", "ann", backgroundScope, source)) { currentTime }

    private fun QuickDrawPlay.content() =
        QuickDrawContent.of(session, followed.value, "ann") { it.replaceFirstChar(Char::uppercase) }

    private fun QuickDrawPlay.round() = content() as QuickDrawContent.Round

    @Test
    fun openingJoinsAndWaits() = runTest {
        val source = server(this)
        val play = play(source)
        assertEquals(QuickDrawContent.Loading, play.content())
        play.resume()
        runCurrent()
        assertEquals(listOf("join"), source.calls)
        assertEquals(listOf(true), source.watching)
        assertNull((play.content() as QuickDrawContent.Waiting).round)
        advanceTimeBy(15_100)
        assertEquals(listOf(true, true), source.watching)
        assertEquals(listOf("join", "next"), source.calls)
        play.stop()
        assertEquals(listOf(true, true, false), source.watching)
        advanceTimeBy(60_000)
        assertEquals(listOf("join", "next", "leave"), source.calls)
        assertEquals(3, source.watching.size)
    }

    @Test
    fun theHostStartsTheGame() = runTest {
        val source = server(this)
        fun lobby(host: String?, vararg here: String) {
            source.show(FakeQuickDraw.waiting.copy(lobby = DrawLobby(host, here.toList())))
            runCurrent()
        }
        val play = play(source)
        val waiting = { play.content() as QuickDrawContent.Waiting }
        play.resume()
        lobby("ann", "ann")
        waiting().let {
            assertEquals("Waiting for someone else to open the game…", it.hint)
            assertEquals(true to false, it.isHost to it.canStart)
        }
        lobby("ann", "ann", "ben")
        waiting().let {
            assertEquals("Tap Play when everyone is here.", it.hint)
            assertEquals(listOf(LobbyPerson("ann", "You"), LobbyPerson("ben", "Ben")), it.people)
            assertTrue(it.canStart)
        }
        source.latency = 100
        play.start()
        play.start()
        runCurrent()
        assertEquals(true to false, waiting().isStarting to waiting().canStart)
        advanceTimeBy(300)
        assertEquals(1, source.calls.count { it == "start" })
        source.failure = GameException(Reason.NOT_HOST)
        play.start()
        advanceTimeBy(300)
        assertEquals("Only the host can start the game.", waiting().problem)
        source.failure = null
        lobby("ben", "ben", "ann")
        waiting().let {
            assertEquals("Waiting for Ben to start…", it.hint)
            assertEquals(false to false, it.isHost to it.canStart)
        }
        // Only people with older apps, or an older server: it begins by itself.
        lobby(null, "ben", "ann")
        assertNull(waiting().hint)
        source.draw("ben")
        runCurrent()
        source.calls.clear()
        play.start()
        play.stop()
        advanceTimeBy(1_000)
        assertEquals(emptyList<String>(), source.calls)
    }

    @Test
    fun comingBackWaitsUntilTheServerKnowsAboutLeaving() = runTest {
        val source = server(this)
        val play = play(source)
        play.resume()
        runCurrent()
        source.latency = 500
        play.pause()
        play.resume()
        advanceTimeBy(900)
        assertEquals(listOf("join", "leave"), source.calls)
        advanceTimeBy(200)
        assertEquals("join", source.calls.last())
    }

    @Test
    fun guessesSomeoneElsesDrawing() = runTest {
        val source = server(this)
        source.draw("ben")
        val play = play(source)
        play.resume()
        runCurrent()
        source.strokes.value = listOf(StrokePart(1, 0, 0, DrawColor.RED, listOf(1, 2, 3, 4)), StrokePart(9, 0, 0, DrawColor.RED, listOf(1, 2)))
        source.guesses.value = listOf(WrongGuess("a", "cat", "house", 1), WrongGuess("b", "ann", "tent", 2))
        runCurrent()
        play.round().let {
            assertEquals(QuickDrawContent.Role.GUESSER, it.role)
            assertEquals("Ben is drawing", it.title)
            assertEquals("_ _ _   _ _ _", it.detail)
            assertEquals("2 words: 3 and 3 letters", it.spokenDetail)
            assertEquals(45, it.secondsLeft)
            assertEquals(1, it.parts.size)
            assertEquals(listOf("Cat: house", "You: tent"), it.guesses)
        }
        // Not this person's canvas.
        play.penDown(1, 1)
        play.penUp()
        assertTrue(source.sent.isEmpty())
        play.type(" cat \n")
        play.guess()
        assertEquals("", play.round().typed)
        runCurrent()
        assertEquals("1 cat", source.calls.last())
        assertEquals("“cat” isn't it", play.round().message)
        source.failure = GameException(null, "No connection.")
        play.type("dog")
        play.guess()
        runCurrent()
        assertEquals("dog", play.round().typed)
        assertEquals("No connection.", play.round().problem)
        source.failure = null
        source.isRight = true
        play.guess()
        runCurrent()
        assertNull(play.round().problem)
        assertNull(play.round().message)
        source.show(source.game.value.live!!.copy(phase = Phase.REVEAL, word = "hot dog", winnerId = "ann", points = mapOf("ann" to 90), scores = mapOf("ann" to 90)))
        runCurrent()
        play.round().let {
            assertEquals("It was “hot dog”", it.title)
            assertEquals("You guessed it!", it.detail)
            assertEquals(listOf("90" to "+90", "0" to null), it.scores.map { score -> score.points to score.detail })
            assertFalse(it.scores.any { score -> score.isWinner })
        }
    }

    @Test
    fun sharesWhatIsTypedNowAndThen() = runTest {
        val source = server(this)
        source.draw("ben")
        val play = play(source)
        play.resume()
        runCurrent()
        play.type("b")
        runCurrent()
        // The next ones wait, and only the latest goes out.
        for (text in listOf("be", "bea", "be")) {
            advanceTimeBy(30)
            play.type(text)
        }
        runCurrent()
        assertEquals(listOf<String?>("b"), source.drafts)
        advanceTimeBy(200)
        assertEquals(listOf("b", "be"), source.drafts)
        play.type("be ")
        advanceTimeBy(400)
        assertEquals(2, source.drafts.size)
        play.type("")
        advanceTimeBy(400)
        assertEquals(listOf("b", "be", null), source.drafts)
        source.drafts.clear()

        // A sent guess stays until it was judged.
        source.latency = 150
        play.type("boat")
        play.guess()
        advanceTimeBy(250)
        assertEquals(listOf<String?>("boat"), source.drafts)
        advanceTimeBy(300)
        assertEquals(listOf("boat", null), source.drafts)
        // The next one may already be on its way by then.
        play.type("ship")
        play.guess()
        advanceTimeBy(100)
        play.type("s")
        advanceTimeBy(1_000)
        assertEquals(listOf("boat", null, "ship", "s"), source.drafts)

        // It goes with the round, and nothing is written between rounds.
        source.show(source.game.value.live!!.copy(phase = Phase.REVEAL, word = "hot dog"))
        runCurrent()
        assertEquals(null, source.drafts.last())
        val count = source.drafts.size
        play.type("late")
        advanceTimeBy(1_000)
        assertEquals(count, source.drafts.size)
        source.draw("ben", round = 2)
        advanceTimeBy(1_000)
        assertEquals(count, source.drafts.size)
        play.type("x")
        runCurrent()
        play.stop()
        runCurrent()
        assertEquals(listOf("x", null), source.drafts.drop(count))
        assertEquals(0, source.draftsAsked)
    }

    @Test
    fun onlyTheDrawerSeesTyping() = runTest {
        val source = server(this)
        source.word = "hot dog"
        source.game.value = source.game.value.copy(playerIds = listOf("ann", "ben", "cat"))
        source.draw("ann")
        val play = play(source)
        play.resume()
        runCurrent()
        assertEquals(emptyList<GuessPill>(), play.round().pills)
        source.typing.value = listOf(GuessDraft("cat", "ho"), GuessDraft("ben", "boat"))
        runCurrent()
        val cat = GuessPill("cat", "Cat", "ho", GuessPill.State.TYPING)
        assertEquals(listOf(GuessPill("ben", "Ben", "boat", GuessPill.State.TYPING), cat), play.round().pills)
        // Judged, with the draft still there.
        source.guesses.value = listOf(WrongGuess("a", "ben", "boat", 1))
        runCurrent()
        assertEquals(listOf(cat, GuessPill("ben", "Ben", "boat", GuessPill.State.WRONG)), play.round().pills)
        source.typing.value = listOf(GuessDraft("ben", "s"))
        runCurrent()
        assertEquals(
            listOf(GuessPill("ben", "Ben", "s", GuessPill.State.TYPING), GuessPill("guess a", "Ben", "boat", GuessPill.State.WRONG)),
            play.round().pills,
        )
        play.type("ann draws")
        advanceTimeBy(1_000)
        assertTrue(source.drafts.isEmpty())
        source.show(source.game.value.live!!.copy(phase = Phase.REVEAL, word = "hot dog", winnerId = "ben"))
        runCurrent()
        assertEquals(
            listOf(GuessPill("ben", "Ben", "hot dog", GuessPill.State.RIGHT), GuessPill("guess a", "Ben", "boat", GuessPill.State.WRONG)),
            play.round().pills,
        )
        assertTrue(play.session.drafts.isEmpty())
        source.draw("ben", round = 2)
        runCurrent()
        assertNull(play.round().pills)
        assertEquals(1, source.draftsAsked)
        play.stop()
    }

    @Test
    fun drawsInPartsAndTakesThemBack() = runTest {
        val source = server(this)
        source.word = "hot dog"
        source.draw("ann")
        val play = play(source)
        play.resume()
        runCurrent()
        assertEquals("Draw “hot dog”", play.round().title)
        play.choose(DrawColor.BLUE)
        play.penDown(10, 10)
        play.penMove(11, 11)
        play.penMove(20, 20)
        assertTrue(source.sent.isEmpty())
        assertEquals(listOf(10, 10, 20, 20), play.round().parts.single().points)
        advanceTimeBy(260)
        play.penMove(30, 30)
        play.penUp()
        // The second part begins where the first ended, so there is no gap.
        assertEquals(
            listOf(StrokePart(1, 0, 0, DrawColor.BLUE, listOf(10, 10, 20, 20)), StrokePart(1, 0, 1, DrawColor.BLUE, listOf(20, 20, 30, 30))),
            source.sent,
        )
        play.penDown(500, 500)
        play.penUp()
        assertEquals("1_1_0", source.sent.last().id)
        assertEquals(listOf(500, 500), source.sent.last().points)
        play.undo()
        assertEquals(listOf("1_1_0"), source.erased.map { it.id })
        assertEquals(2, play.round().parts.size)
        // An old picture from the server doesn't bring it back.
        source.strokes.value = source.sent.toList()
        runCurrent()
        assertEquals(2, play.round().parts.size)
        play.clear()
        assertEquals(3, source.erased.size)
        assertFalse(play.round().canErase)
        play.penDown(1, 1)
        play.penUp()
        // Never a number twice: the old one may still be on its way out.
        assertEquals("1_2_0", source.sent.last().id)
        // A long line goes out before it gets too long for the rules.
        play.penDown(0, 0)
        repeat(300) { play.penMove((it + 1) * 3 % 1000, if (it % 2 == 0) 0 else 9) }
        play.penUp()
        assertTrue(source.sent.all { it.points.size <= QuickDraw.MAX_PART_NUMBERS })
    }

    @Test
    fun goesOnWithADrawingAfterReopening() = runTest {
        val source = server(this)
        source.word = "hot dog"
        source.draw("ann")
        source.strokes.value = listOf(StrokePart(1, 4, 0, DrawColor.RED, listOf(1, 2, 3, 4)))
        val play = play(source)
        play.resume()
        runCurrent()
        assertEquals(1, play.round().parts.size)
        play.penDown(5, 5)
        play.penUp()
        assertEquals("1_5_0", source.sent.single().id)
        play.pause()
        play.resume()
        runCurrent()
        assertEquals(2, play.round().parts.size)
    }

    @Test
    fun asksForTheNextRoundWhenTheTimeIsUp() = runTest {
        val source = server(this)
        source.latency = 100
        val play = play(source)
        play.resume()
        advanceTimeBy(1_000)
        source.draw("ben")
        source.word = "yak"
        advanceTimeBy(2_500)
        assertEquals(45, play.round().secondsLeft)
        advanceTimeBy(10_000)
        assertEquals(35, play.round().secondsLeft)
        source.calls.clear()
        advanceTimeBy(34_000)
        assertFalse("next" in source.calls.drop(3))
        source.calls.clear()
        advanceTimeBy(1_500)
        assertEquals(listOf("next"), source.calls)
        assertEquals(0, play.round().secondsLeft)
        advanceTimeBy(2_200)
        assertEquals(2, source.calls.size)
        source.draw("ann", round = 2)
        advanceTimeBy(500)
        assertEquals("join", source.calls.last())
        assertEquals("Draw “yak”", play.round().title)
        assertEquals("Round 2 of 10", play.round().round)
    }

    @Test
    fun endsWithTheScoresOrTheReason() = runTest {
        val source = server(this)
        source.draw("ben")
        val play = play(source)
        play.resume()
        runCurrent()
        source.game.value = source.game.value.copy(
            isFinished = true, live = DrawLive(Phase.WAITING, 10, 10, mapOf("ben" to 620, "ann" to 100)),
        )
        runCurrent()
        val results = play.content() as QuickDrawContent.Results
        assertEquals("Ben won Doodle Guess with 620 points", results.status)
        assertEquals(listOf("ben", "ann"), results.scores.map { it.uid })
        val calls = source.calls.size
        advanceTimeBy(60_000)
        assertEquals(calls, source.calls.size)

        val full = server(this).apply { failure = GameException(Reason.FULL) }
        val refused = play(full)
        refused.resume()
        advanceTimeBy(60_000)
        assertEquals(QuickDrawContent.Message(Reason.FULL.text), refused.content())
        assertEquals(1, full.calls.size)
        // A lost connection is tried again.
        val offline = server(this).apply { failure = GameException(null, "No connection.") }
        val later = play(offline)
        later.resume()
        runCurrent()
        assertEquals(QuickDrawContent.Message("No connection."), later.content())
        offline.failure = null
        advanceTimeBy(2_100)
        assertTrue(later.content() is QuickDrawContent.Waiting)
        later.stop()
    }

    @Test
    fun soundsFollowTheGame() = runTest {
        val source = server(this)
        val play = play(source)
        play.resume()
        runCurrent()
        val heard = mutableListOf<GameSound>()
        backgroundScope.launch { quickDrawSounds(play) { heard += it } }
        fun pass(seconds: Int) = repeat(seconds) {
            advanceTimeBy(1_000)
            runCurrent()
            // Compose does this in the app.
            Snapshot.sendApplyNotifications()
            runCurrent()
        }
        runCurrent()
        source.draw("ben")
        pass(40)
        assertEquals(listOf(GameSound.ROUND_START), heard)
        pass(10)
        assertEquals(List(5) { GameSound.TICK }, heard.drop(1))
        heard.clear()
        source.show(source.game.value.live!!.copy(phase = Phase.REVEAL, word = "hot dog", winnerId = "ben", endsAt = AHEAD + currentTime + 6_000))
        pass(3)
        assertEquals(listOf(GameSound.CORRECT), heard)
        source.game.value = source.game.value.copy(isFinished = true, live = DrawLive(Phase.WAITING, 10, 10, mapOf("ben" to 620)))
        pass(3)
        assertEquals(listOf(GameSound.CORRECT, GameSound.WIN), heard)
        play.stop()
    }

    @Test
    fun cardAndWords() {
        val name = { uid: String -> uid.replaceFirstChar(Char::uppercase) }
        val live = DrawLive(Phase.DRAWING, 3, 10, drawerId = "ben")
        val card = { game: ChatGame, results: QuickDrawResults? ->
            GameCardState.of(GameKind.QuickDrawGame, FollowedGame(game, results), "ann", name)
        }
        assertEquals(GameCardState("Draw and guess together, live", action = "Join"), card(ChatGame(live = FakeQuickDraw.waiting), null))
        assertEquals(GameCardState("Round 3 of 10", action = "Join"), card(ChatGame(playerIds = listOf("ann"), playedIds = listOf("ann"), live = live), null))
        val others = List(16) { "p$it" }
        assertEquals(GameCardState("Round 3 of 10. This game is full."), card(ChatGame(playerIds = others, live = live), null))
        assertEquals("Join", card(ChatGame(playerIds = others.drop(1) + "ann", live = live), null).action)
        val done = ChatGame(true, listOf("ann", "ben"), listOf("ann", "ben"), live = live)
        val ended = card(done, QuickDrawResults(mapOf("ann" to 620, "ben" to 620), 10))
        assertEquals("Ann and Ben tied at Doodle Guess with 620 points", ended.status)
        val texts = GameContract.quickDraw("resultTexts")
        fun result(vararg scores: Pair<String, Int>) =
            QuickDrawTexts.result(QuickDrawTexts.scores(scores.map { it.first }, scores.toMap(), name))
        assertEquals(texts["one"], result("ann" to 620, "ben" to 1))
        assertEquals(texts["two"], result("ann" to 620, "ben" to 620))
        assertEquals(texts["none"], result("ann" to 0))
        // The results are in the game itself until it ends.
        assertFalse(FollowedGame(done.copy(isFinished = false)).canReadResults("ann"))
        assertTrue(FollowedGame(done).canReadResults("cat"))
    }
}
