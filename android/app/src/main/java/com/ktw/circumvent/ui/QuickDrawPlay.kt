package com.ktw.circumvent.ui

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.GameException
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.DrawColor
import com.ktw.circumvent.model.DrawLive
import com.ktw.circumvent.model.DrawReply
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GuessDraft
import com.ktw.circumvent.model.QuickDraw
import com.ktw.circumvent.model.StrokePart
import com.ktw.circumvent.model.WrongGuess
import kotlin.math.abs
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.launch

/** What has been drawn in one round, as this phone knows it. */
data class DrawCanvas(
    val round: Int = 0,
    val parts: List<StrokePart> = emptyList(),
    /** The server has said what was there. Not before, or new lines could collide with earlier ones. */
    val isLoaded: Boolean = false,
    /** This person drew here since the game opened. From then on, this phone knows best. */
    val isOwn: Boolean = false,
    /** For the next line. Never used again after undoing. */
    val nextStroke: Int = 0,
) {
    fun loading(stored: List<StrokePart>): DrawCanvas =
        if (isOwn) this else copy(parts = stored, isLoaded = true, nextStroke = (stored.maxOfOrNull { it.stroke } ?: -1) + 1)

    fun drawing(part: StrokePart) = copy(parts = parts + part, isOwn = true)

    fun erasing(erased: List<StrokePart>) = copy(parts = parts - erased.toSet(), isOwn = true)

    /** All of the latest line. */
    val lastStroke: List<StrokePart> get() = parts.filter { it.stroke == parts.last().stroke }
}

/** One person at a game of Quick Draw. How the game itself stands is in [DrawLive]. */
data class QuickDrawSession(
    /** Has a place, and everything runs. */
    val isJoined: Boolean = false,
    /** This person is the host and tapped Play. */
    val isStarting: Boolean = false,
    /** Why this game can't be played; there is nothing to try again. */
    val refusal: String? = null,
    /** Why the last thing didn't work. */
    val problem: String? = null,
    /** This person's word, with the round it is for. */
    val word: Pair<Int, String>? = null,
    /** Of the drawing time. */
    val secondsLeft: Int = QuickDraw.DRAW_SECONDS,
    val typed: String = "",
    /** The guess that just wasn't right. */
    val missed: String? = null,
    val color: DrawColor = DrawColor.BLACK,
    val canvas: DrawCanvas = DrawCanvas(),
    /** The line under the finger, from where its last sent part ended. */
    val pen: StrokePart? = null,
    val guesses: List<WrongGuess> = emptyList(),
    /** What the others are typing, while this person draws. */
    val drafts: List<GuessDraft> = emptyList(),
)

/**
 * Plays Quick Draw while its screen shows. Nothing on the server watches the clock, so the app asks
 * it to go on when the time is up; what comes of that arrives in the game's document, like
 * everything the others do.
 *
 * @param clock Milliseconds that go on while the phone sleeps. The phone's own time can be wrong,
 * so times are counted from what the server says it is.
 */
class QuickDrawPlay(
    override val gameId: String,
    private val games: ChatGames,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
) : OpenGame {
    val followed: StateFlow<FollowedGame> = games.follow(gameId)
    var session by mutableStateOf(QuickDrawSession())
        private set

    /** Has had a place since the game was opened, so this person may talk with the others, also at the end. */
    var wasJoined by mutableStateOf(false)
        private set

    private val ownVoice = lazy {
        GameVoice(gameId, games, games.voiceTools(), followed.map { followed ->
            followed.game?.live?.let { it.phase != DrawLive.Phase.DRAWING } == true
        }.distinctUntilChanged())
    }
    val voice: GameVoice by ownVoice

    private var watching: Job? = null

    /** Telling the server that this person left the lobby, which mustn't get there after they came back. */
    private var leaving: Job? = null

    /** What the person who draws should see of this one's typing. Also a guess that is still being judged. */
    private val draft = MutableStateFlow("")

    /** From [clock] to the server's time. */
    private var ahead = 0L

    /** How long the call took that [ahead] is from. The quickest one says it best. */
    private var quickest = Long.MAX_VALUE

    private val live: DrawLive? get() = followed.value.game?.takeIf { !it.isFinished }?.live

    /** The game is on the screen. Joins it, also after a while away. */
    fun resume() {
        if (watching?.isActive == true) return
        session = session.copy(refusal = null, problem = null)
        watching = games.scope.launch {
            leaving?.join()
            if (followed.mapNotNull { it.game }.first().isFinished || !join()) return@launch
            val jobs = listOf(
                launch { keepWatching() },
                launch { keepTime() },
                launch { followStrokes() },
                launch { followGuesses() },
                launch { followDrafts() },
                launch { shareDraft() },
                launch { sendWhileDrawing() },
            )
            followed.first { it.game?.isFinished == true }
            jobs.forEach { it.cancel() }
        }
    }

    /** The game went off the screen, so nobody waits for this person to draw. */
    fun pause() {
        if (watching == null) return
        penUp()
        watching?.cancel()
        watching = null
        if (session.isJoined && live != null) games.source.setWatching(games.chatId, gameId, games.uid, false)
        if (session.isJoined && live?.isLobby == true) {
            leaving = games.scope.launch {
                try {
                    games.source.leaveQuickDraw(games.chatId, gameId)
                } catch (_: GameException) {
                    // The server notices by itself a little later.
                }
            }
        }
        session = session.copy(isJoined = false, isStarting = false, pen = null)
    }

    /** The host has seen enough people come. The game's document says when it has begun. */
    fun start() {
        if (session.isStarting || !session.isJoined || live?.isLobby != true) return
        session = session.copy(isStarting = true)
        games.scope.launch {
            ask { games.source.startQuickDraw(games.chatId, gameId) }
            session = session.copy(isStarting = false)
        }
    }

    override fun stop() {
        pause()
        if (ownVoice.isInitialized()) voice.leave()
    }

    /** Tries until it works. False when the game has just ended. */
    private suspend fun join(): Boolean {
        while (true) {
            if (ask { games.source.joinQuickDraw(games.chatId, gameId) } != null) {
                session = session.copy(isJoined = true)
                wasJoined = true
                return true
            }
            if (followed.value.game?.isFinished == true) return false
            delay(RETRY_MS)
        }
    }

    /** Null when it didn't work, which [session] then says. */
    private suspend fun ask(call: suspend () -> DrawReply): DrawReply? {
        val askedAt = clock()
        return try {
            call().also { reply ->
                val took = clock() - askedAt
                if (took <= quickest) {
                    quickest = took
                    // The server looked at its clock about halfway.
                    ahead = reply.now - askedAt - took / 2
                }
                session = session.copy(problem = null, word = reply.word?.let { reply.round to it } ?: session.word)
            }
        } catch (error: GameException) {
            when (error.reason) {
                // The game's document says so too, and then the results show.
                Reason.ENDED -> session = session.copy(problem = null)
                Reason.DELETED, Reason.FULL, Reason.UNAVAILABLE, Reason.NOT_READY -> {
                    session = session.copy(refusal = error.message)
                    // Asking again wouldn't help. Opening the game again tries once more.
                    watching?.cancel()
                }
                else -> session = session.copy(problem = error.message)
            }
            null
        }
    }

    private suspend fun keepWatching() {
        while (true) {
            games.source.setWatching(games.chatId, gameId, games.uid, true)
            delay(WATCHING_MS)
        }
    }

    /** Counts down, and asks for what comes next. */
    private suspend fun keepTime() = followed.map { it.game?.live }.distinctUntilChanged().collectLatest { live ->
        when (live?.phase) {
            null -> Unit
            // In the lobby the server wants to hear who is still there. Later, this is for someone who lost
            // the connection and was forgotten.
            DrawLive.Phase.WAITING -> while (true) {
                delay(WATCHING_MS)
                next()
            }
            DrawLive.Phase.DRAWING, DrawLive.Phase.REVEAL -> coroutineScope {
                if (live.isDrawnBy(games.uid)) launch { fetchWord(live.round) }
                while (true) {
                    val msLeft = live.endsAt - (clock() + ahead)
                    if (live.phase == DrawLive.Phase.DRAWING) {
                        // The time begins a little later than the round, so the word is there first.
                        val seconds = ((msLeft + 999) / 1000).coerceIn(0, QuickDraw.DRAW_SECONDS.toLong()).toInt()
                        if (seconds != session.secondsLeft) session = session.copy(secondsLeft = seconds)
                    }
                    if (msLeft <= 0) break
                    delay((msLeft % 1000).takeIf { it > 0 } ?: 1000)
                }
                // One after the other, so usually the first one does it for everyone.
                val place = followed.value.game?.playerIds?.indexOf(games.uid) ?: 0
                delay(place.coerceIn(0, MAX_TURNS) * TURN_MS)
                while (true) {
                    next()
                    delay(RETRY_MS)
                }
            }
        }
    }

    private suspend fun next() = ask { games.source.nextQuickDraw(games.chatId, gameId) }

    private suspend fun fetchWord(round: Int) {
        while (session.word?.first != round) {
            ask { games.source.joinQuickDraw(games.chatId, gameId) }
            if (session.word?.first != round) delay(RETRY_MS)
        }
    }

    /** The round that is on the canvas. */
    private fun rounds(): Flow<Int?> =
        followed.map { it.game?.live?.takeIf { live -> live.phase != DrawLive.Phase.WAITING }?.round }.distinctUntilChanged()

    private suspend fun followStrokes() = rounds().collectLatest { round ->
        // The same round again after a while away.
        if (round != session.canvas.round) session = session.copy(canvas = DrawCanvas(round ?: 0), pen = null)
        if (round == null) return@collectLatest
        games.source.observeStrokes(games.chatId, gameId, round).keepListening().collect { parts ->
            session = session.copy(canvas = session.canvas.loading(parts))
        }
    }

    private suspend fun followGuesses() = rounds().collectLatest { round ->
        session = session.copy(guesses = emptyList(), missed = null, typed = "")
        if (round == null) return@collectLatest
        games.source.observeWrongGuesses(games.chatId, gameId, round).keepListening().collect { guesses ->
            session = session.copy(guesses = guesses)
        }
    }

    /** The round being drawn, for the person who draws it or for everyone else. */
    private fun roundsToDraw(isOwn: Boolean): Flow<Int?> = followed
        .map { it.game?.live?.takeIf { live -> live.phase == DrawLive.Phase.DRAWING && live.isDrawnBy(games.uid) == isOwn }?.round }
        .distinctUntilChanged()

    private suspend fun followDrafts() = roundsToDraw(isOwn = true).collectLatest { round ->
        session = session.copy(drafts = emptyList())
        if (round == null) return@collectLatest
        games.source.observeDrafts(games.chatId, gameId, round).keepListening().collect { drafts ->
            session = session.copy(drafts = drafts.filter { it.uid != games.uid })
        }
    }

    /** The first letter goes out at once, and then the latest text every [DRAFT_MS] while it changes. */
    private suspend fun shareDraft() = roundsToDraw(isOwn = false).collectLatest { round ->
        draft.value = ""
        if (round == null) return@collectLatest
        var shared = ""
        fun share(text: String) {
            games.source.setDraft(games.chatId, gameId, games.uid, round, text.ifEmpty { null })
            shared = text
        }
        try {
            draft.collect { text ->
                if (text == shared || (text.isNotEmpty() && session.secondsLeft == 0)) return@collect
                share(text)
                delay(DRAFT_MS)
            }
        } finally {
            // The round is over, or the game went off the screen.
            if (shared.isNotEmpty()) share("")
        }
    }

    // ---------------------------------------------------------------
    // Drawing
    // ---------------------------------------------------------------

    private val canDraw: Boolean
        get() = session.isJoined && session.canvas.isLoaded && session.secondsLeft > 0 &&
            live?.let { it.isDrawnBy(games.uid) && it.round == session.canvas.round } == true

    fun choose(color: DrawColor) {
        session = session.copy(color = color)
    }

    /** Coordinates are those of [StrokePart]. */
    fun penDown(x: Int, y: Int) {
        if (!canDraw) return
        // A second finger, or a line whose end never came.
        penUp()
        val canvas = session.canvas
        session = session.copy(
            pen = StrokePart(canvas.round, canvas.nextStroke, 0, session.color, listOf(x, y)),
            canvas = canvas.copy(nextStroke = canvas.nextStroke + 1, isOwn = true),
        )
    }

    fun penMove(x: Int, y: Int) {
        val pen = session.pen ?: return
        val (lastX, lastY) = pen.points.takeLast(2)
        if (abs(x - lastX) + abs(y - lastY) < SMALLEST_MOVE) return
        session = session.copy(pen = pen.copy(points = pen.points + x + y))
        if (pen.points.size + 2 >= QuickDraw.MAX_PART_NUMBERS) sendPen()
    }

    fun penUp() {
        val pen = session.pen ?: return
        // A tap is a dot.
        if (pen.part == 0 && pen.points.size == 2) send(pen) else sendPen()
        session = session.copy(pen = null)
    }

    private suspend fun sendWhileDrawing(): Nothing {
        while (true) {
            delay(PART_MS)
            sendPen()
        }
    }

    /** What has been added since the last time. */
    private fun sendPen() {
        val pen = session.pen?.takeIf { it.points.size > 2 } ?: return
        send(pen)
        session = session.copy(pen = pen.copy(part = pen.part + 1, points = pen.points.takeLast(2)))
    }

    private fun send(part: StrokePart) {
        if (!canDraw) return
        session = session.copy(canvas = session.canvas.drawing(part))
        games.source.sendStroke(games.chatId, gameId, part)
    }

    fun undo() {
        if (session.canvas.parts.isNotEmpty()) erase { lastStroke }
    }

    fun clear() = erase { parts }

    private fun erase(which: DrawCanvas.() -> List<StrokePart>) {
        if (!canDraw || session.pen != null) return
        val erased = session.canvas.which()
        if (erased.isEmpty()) return
        session = session.copy(canvas = session.canvas.erasing(erased))
        games.source.eraseStrokes(games.chatId, gameId, erased)
    }

    // ---------------------------------------------------------------
    // Guessing
    // ---------------------------------------------------------------

    fun type(text: String) {
        session = session.copy(typed = text.replace('\n', ' ').take(QuickDraw.MAX_GUESS_LENGTH), missed = null)
        draft.value = QuickDraw.tidy(session.typed)
    }

    /** The box is free for the next guess at once; every second counts. */
    fun guess() {
        val guess = QuickDraw.tidy(session.typed)
        val round = live?.takeIf { it.phase == DrawLive.Phase.DRAWING && it.drawerId != games.uid }?.round ?: return
        if (guess.isEmpty() || !session.isJoined) return
        session = session.copy(typed = "", missed = null)
        games.scope.launch {
            val reply = ask { games.source.guessDrawing(games.chatId, gameId, round, guess) }
            if (live?.round != round) return@launch
            session = when {
                // Didn't get there: it can be sent again, unless there is a newer one.
                reply == null -> session.copy(typed = session.typed.ifEmpty { guess })
                reply.isCorrect == false -> session.copy(missed = guess)
                else -> session
            }
            // Until now, so the person who draws sees it turn into a guess. Unless the next one is on its way.
            draft.value = QuickDraw.tidy(session.typed)
        }
    }

    companion object {
        /** How often the drawer's line goes out. */
        const val PART_MS = 250L

        /** How often what someone types goes out, at most. */
        const val DRAFT_MS = 200L

        /** How often the app says someone is watching; the server forgets them after 40 seconds. */
        const val WATCHING_MS = 15_000L
        const val RETRY_MS = 2_000L
        private const val TURN_MS = 300L
        private const val MAX_TURNS = 6

        /** A shorter one can't be seen. */
        private const val SMALLEST_MOVE = 4
    }
}
