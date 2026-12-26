package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.DrawColor
import com.ktw.circumvent.model.DrawLive
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.GuessDraft
import com.ktw.circumvent.model.QuickDraw
import com.ktw.circumvent.model.StrokePart
import com.ktw.circumvent.model.WrongGuess

/** One person in the scores of Quick Draw. */
data class QuickDrawScore(
    override val uid: String,
    override val name: String,
    val score: Int,
    override val isWinner: Boolean,
    /** What the last round brought them. */
    val gained: Int = 0,
) : PlayerScore {
    override val points: String get() = GemBlitz.number(score)
    override val detail: String? get() = if (gained > 0) "+$gained" else null
    override val spoken: String
        get() = "$name, ${GemBlitzTexts.points(score)}" + (if (gained > 0) ", $gained more" else "") + if (isWinner) ", winner" else ""
}

object QuickDrawTexts {
    /** Everyone who was there for a round, most points first. */
    fun scores(playedIds: List<String>, scores: Map<String, Int>, name: (String) -> String?): List<QuickDrawScore> {
        val winners = QuickDraw.winners(playedIds, scores)
        return playedIds.map { QuickDrawScore(it, GameTexts.name(name(it)), scores[it] ?: 0, it in winners) }
            .sortedByDescending { it.score }
    }

    /** "Logan won Doodle Guess with 340 points", as in the notification; see `drawResultText` in `quickDraw.ts`. */
    fun result(scores: List<QuickDrawScore>): String {
        val winners = scores.filter { it.isWinner }
        val points = "${winners.firstOrNull()?.score ?: return "Doodle Guess ended without a winner"} points"
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won Doodle Guess with $points" else "$names tied at Doodle Guess with $points"
    }

    /** In the thread, while the game goes on. Without who is drawing: nobody may have it open any more. */
    fun card(game: ChatGame, uid: String): String {
        val live = game.live
        return when {
            live == null || live.round == 0 -> "Draw and guess together, live"
            !game.hasPlace(uid) -> "${round(live)}. This game is full."
            else -> round(live)
        }
    }

    fun round(live: DrawLive): String = "Round ${live.round} of ${live.rounds}"

    /** "_ _ _   _ _ _" for "hot dog". */
    fun blanks(lengths: List<Int>): String = lengths.joinToString("   ") { List(it) { "_" }.joinToString(" ") }

    /** For TalkBack: "2 words: 3 and 3 letters". */
    fun spokenBlanks(lengths: List<Int>): String =
        if (lengths.size == 1) "${lengths[0]} letters" else "${lengths.size} words: ${GameTexts.together(lengths.map { it.toString() })} letters"
}

/** Someone's guess, large enough for the person who draws to read at a glance. */
data class GuessPill(
    /** The same while someone types, sends that, and types again, so one turns into the other. */
    val key: String,
    val name: String,
    val text: String,
    val state: State,
) {
    enum class State(val label: String) { TYPING("is typing"), WRONG("guessed"), RIGHT("guessed it") }

    val spoken: String get() = "$name ${state.label}: $text"

    companion object {
        /** Older guesses would only be in the way. */
        private const val SHOWN_GUESSES = 6

        /** Who guessed it, then what is being typed, then the wrong guesses with the latest first. */
        fun of(live: DrawLive, guesses: List<WrongGuess>, drafts: List<GuessDraft>, playerIds: List<String>, name: (String) -> String): List<GuessPill> {
            val latest = guesses.associateBy { it.uid }
            val isDrawing = live.phase == DrawLive.Phase.DRAWING
            // A guess that was judged is there a moment before its draft is gone.
            val typing = drafts.filter { isDrawing && it.text != latest[it.uid]?.text }.sortedBy { playerIds.indexOf(it.uid) }
            val right = live.winnerId?.takeUnless { isDrawing }
            val busy = typing.map { it.uid }.toSet() + setOfNotNull(right)
            return listOfNotNull(right?.let { GuessPill(it, name(it), live.word.orEmpty(), State.RIGHT) }) +
                typing.map { GuessPill(it.uid, name(it.uid), it.text, State.TYPING) } +
                guesses.takeLast(SHOWN_GUESSES).reversed().map {
                    val key = if (it.id == latest[it.uid]?.id && it.uid !in busy) it.uid else "guess ${it.id}"
                    GuessPill(key, name(it.uid), it.text, State.WRONG)
                }
        }
    }
}

/** What the screen of a game of Quick Draw shows. */
sealed interface QuickDrawContent {
    data object Loading : QuickDrawContent

    data class Message(val text: String) : QuickDrawContent

    /** In the lobby, or for a second person to come back. */
    data class Waiting(
        /** Null before the first round. */
        val round: String?,
        val scores: List<QuickDrawScore>,
        val problem: String?,
        /** Everyone in the lobby. Empty after the first round. */
        val people: List<LobbyPerson> = emptyList(),
        /** What the lobby waits for. Null when nobody is the host, so the game begins with a second person. */
        val hint: String? = null,
        val isHost: Boolean = false,
        val canStart: Boolean = false,
        val isStarting: Boolean = false,
    ) : QuickDrawContent

    data class Round(
        val round: String,
        /** What to draw, who draws, or how the round ended. */
        val title: String,
        /** Below it: the blanks, or who guessed the word. */
        val detail: String?,
        val spokenDetail: String?,
        val role: Role,
        val secondsLeft: Int,
        /** Everything on the canvas, with the line under the finger. */
        val parts: List<StrokePart>,
        val color: DrawColor,
        val canErase: Boolean,
        /** "Ann: sausage", the latest last. */
        val guesses: List<String>,
        /** The same for whoever drew this round, with what is being typed. Null for everyone else. */
        val pills: List<GuessPill>?,
        val typed: String,
        val message: String?,
        val problem: String?,
        val scores: List<QuickDrawScore>,
    ) : QuickDrawContent

    enum class Role { DRAWER, GUESSER, REVEAL }

    data class Results(val status: String, val scores: List<QuickDrawScore>) : QuickDrawContent

    companion object {
        /** More wouldn't fit beside a keyboard. */
        private const val SHOWN_GUESSES = 3

        fun of(session: QuickDrawSession, followed: FollowedGame, uid: String, name: (String) -> String?): QuickDrawContent {
            val game = followed.game
            val live = game?.live
            return when {
                session.refusal != null -> Message(session.refusal)
                game == null || live == null ->
                    if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                game.isFinished -> {
                    val scores = QuickDrawTexts.scores(game.playedIds, live.scores, name)
                    Results(if (scores.isEmpty()) GameTexts.NOBODY_PLAYED else QuickDrawTexts.result(scores), scores)
                }
                !session.isJoined && session.problem == null -> Loading
                !session.isJoined -> Message(session.problem.orEmpty())
                live.phase == DrawLive.Phase.WAITING -> waiting(session, game, live, uid, name)
                else -> round(session, game, live, uid, name)
            }
        }

        private fun waiting(
            session: QuickDrawSession,
            game: ChatGame,
            live: DrawLive,
            uid: String,
            name: (String) -> String?,
        ): Waiting {
            val here = live.lobby?.here.orEmpty()
            val host = live.lobby?.host
            return Waiting(
                round = QuickDrawTexts.round(live).takeIf { live.round > 0 },
                scores = running(game, live, name),
                problem = session.problem,
                people = GameLobby.people(here, uid, name),
                hint = host?.let { GameLobby.hint(it, uid, here.size, name) },
                isHost = host == uid,
                canStart = host == uid && here.size >= GameLobby.MIN_PLAYERS && !session.isStarting,
                isStarting = session.isStarting,
            )
        }

        /** Nobody has won yet. */
        private fun running(game: ChatGame, live: DrawLive, name: (String) -> String?): List<QuickDrawScore> =
            QuickDrawTexts.scores(game.playedIds, live.scores, name)
                .map { it.copy(isWinner = false, gained = live.points[it.uid] ?: 0) }

        private fun round(
            session: QuickDrawSession,
            game: ChatGame,
            live: DrawLive,
            uid: String,
            name: (String) -> String?,
        ): Round {
            val nameOf = { person: String -> GameTexts.name(name(person)) }
            val role = when {
                live.phase == DrawLive.Phase.REVEAL -> Role.REVEAL
                live.drawerId == uid -> Role.DRAWER
                else -> Role.GUESSER
            }
            val ownWord = session.word?.takeIf { it.first == live.round }?.second
            val canvas = session.canvas.takeIf { it.round == live.round } ?: DrawCanvas()
            return Round(
                round = QuickDrawTexts.round(live),
                title = when (role) {
                    Role.REVEAL -> "It was “${live.word.orEmpty()}”"
                    Role.DRAWER -> ownWord?.let { "Draw “$it”" } ?: "Your turn to draw!"
                    Role.GUESSER -> "${nameOf(live.drawerId.orEmpty())} is drawing"
                },
                detail = when (role) {
                    Role.REVEAL -> when (live.winnerId) {
                        null -> "Nobody guessed it"
                        uid -> "You guessed it!"
                        else -> "${nameOf(live.winnerId)} guessed it"
                    }
                    Role.DRAWER -> null
                    Role.GUESSER -> QuickDrawTexts.blanks(live.lengths)
                },
                spokenDetail = if (role == Role.GUESSER) QuickDrawTexts.spokenBlanks(live.lengths) else null,
                role = role,
                secondsLeft = session.secondsLeft,
                parts = canvas.parts + listOfNotNull(session.pen?.takeIf { it.round == live.round }),
                color = session.color,
                canErase = canvas.parts.isNotEmpty(),
                guesses = session.guesses.takeLast(SHOWN_GUESSES).map { "${if (it.uid == uid) "You" else nameOf(it.uid)}: ${it.text}" },
                pills = if (live.drawerId == uid) GuessPill.of(live, session.guesses, session.drafts, game.playerIds, nameOf) else null,
                typed = session.typed,
                message = session.missed?.let { "“$it” isn't it" },
                problem = session.problem,
                scores = running(game, live, name),
            )
        }

        val deleted: QuickDrawContent = Message(Reason.DELETED.text)
    }
}
