package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.BombEvent
import com.ktw.circumvent.model.BombProblem
import com.ktw.circumvent.model.BombState
import com.ktw.circumvent.model.BombTurn
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.WordBomb
import java.util.Locale

/** How many rounds of Word Bomb one person has won. */
data class WordBombScore(
    override val uid: String,
    override val name: String,
    val wins: Int,
    override val isWinner: Boolean,
) : PlayerScore {
    override val points: String get() = wins.toString()
    override val spoken: String get() = "$name, ${WordBombTexts.rounds(wins)} won" + if (isWinner) ", winner" else ""
}

object WordBombTexts {
    fun capitals(word: String): String = word.uppercase(Locale.ROOT)

    fun rounds(count: Int): String = if (count == 1) "1 round" else "$count rounds"

    fun lives(count: Int): String = when (count) {
        0 -> "out"
        1 -> "1 life left"
        else -> "$count lives left"
    }

    fun problem(problem: BombProblem, word: String, combo: String): String = when (problem) {
        BombProblem.MISSES_COMBO -> "${capitals(word)} doesn't have ${capitals(combo)} in it"
        BombProblem.USED_WORD -> "${capitals(word)} was already used this round"
        BombProblem.NOT_A_WORD -> "${capitals(word)} isn't in the word list"
        BombProblem.TOO_LATE -> "Too late!"
    }

    /** What just happened, for everyone. */
    fun event(event: BombEvent, lives: Int, uid: String, name: (String) -> String?): String {
        val who = if (event.uid == uid) "You" else GameTexts.name(name(event.uid))
        return when (event) {
            is BombEvent.Found -> "$who: ${capitals(event.word)}"
            is BombEvent.Boom -> "Boom! " + if (lives == 0) {
                if (event.uid == uid) "You're out" else "$who is out"
            } else {
                "$who lost a life"
            }
        }
    }

    /** Everyone who has played, most rounds first. */
    fun scores(playedIds: List<String>, wins: Map<String, Int>, name: (String) -> String?): List<WordBombScore> {
        val most = playedIds.maxOfOrNull { wins[it] ?: 0 } ?: 0
        return playedIds.map { uid ->
            val won = wins[uid] ?: 0
            WordBombScore(uid, GameTexts.name(name(uid)), won, isWinner = won > 0 && won == most)
        }.sortedByDescending { it.wins }
    }

    /** "Logan won Word Fuse with 2 rounds". */
    fun result(scores: List<WordBombScore>): String {
        val winners = scores.filter { it.isWinner }
        // Such as when everyone closed the game in the middle of the first round.
        if (winners.isEmpty()) return if (scores.isEmpty()) GameTexts.NOBODY_PLAYED else "Nobody won a round"
        val names = GameTexts.together(winners.map { it.name })
        val rounds = rounds(winners.first().wins)
        return if (winners.size == 1) "$names won Word Fuse with $rounds" else "$names tied at Word Fuse with $rounds"
    }

    /** How a round ended. */
    fun roundWinner(bomb: BombState, uid: String, name: (String) -> String?): String? = when {
        bomb.round == 0 -> null
        bomb.winner == uid -> "You won round ${bomb.round}!"
        bomb.winner != null -> "${GameTexts.name(name(bomb.winner))} won round ${bomb.round}"
        else -> "Round ${bomb.round} is over"
    }

    /** The card shows the game live, so it's worth opening while others play. */
    fun card(game: ChatGame, bomb: BombState, uid: String, name: (String) -> String?): GameCardState {
        if (game.isFinished) {
            val scores = scores(game.playedIds, bomb.wins, name)
            return GameCardState(result(scores), scores, GameCardState.SEE_RESULTS)
        }
        val isFull = !game.hasPlace(uid)
        val now = bomb.now
        val status = when {
            now != null -> {
                val holder = if (now.uid == uid) "You have" else "${GameTexts.name(name(now.uid))} has"
                "Round ${bomb.round}: $holder the bomb with ${capitals(now.combo)}"
            }
            bomb.circle.isEmpty() -> roundWinner(bomb, uid, name) ?: "Nobody is waiting to play yet"
            else -> {
                val waiting = if (bomb.circle.size == 1) "1 person is" else "${bomb.circle.size} people are"
                listOfNotNull(roundWinner(bomb, uid, name), "$waiting ready to play").joinToString(". ")
            }
        }
        return GameCardState(status, action = if (isFull || now != null && !bomb.isAlive(uid)) "Watch" else "Join")
    }
}

/** Someone in the circle around the bomb. */
data class BombPlayer(
    val uid: String,
    val name: String,
    /** Null between rounds. */
    val lives: Int?,
    val hasBomb: Boolean,
) {
    val spoken: String
        get() = listOfNotNull(name, lives?.let(WordBombTexts::lives), "has the bomb".takeIf { hasBomb }).joinToString(", ")
}

/** @param isBoom The bomb went off. Otherwise someone found a word, or a round began. */
data class BombMoment(val turnNumber: Int, val isBoom: Boolean)

/** What the screen of a game of Word Bomb shows. */
sealed interface WordBombContent {
    /** The last thing that happened, for a bang when it was one. */
    val moment: BombMoment? get() = null

    data object Loading : WordBombContent

    data class Message(val text: String) : WordBombContent

    /** Before the first round and between rounds. */
    data class Waiting(
        /** Who won the last round; null before the first one. */
        val headline: String?,
        /** Who is in the next round. */
        val players: List<LobbyPerson>,
        val scores: List<WordBombScore>,
        /** "Play" or "Start Round 2". Null for those who wait for the host. */
        val action: String?,
        val canStart: Boolean,
        /** What everyone waits for. */
        val hint: String?,
        val isStarting: Boolean,
        val problem: String?,
        val isFirst: Boolean,
        override val moment: BombMoment,
    ) : WordBombContent

    data class Round(
        val number: Int,
        override val moment: BombMoment,
        val turn: BombTurn,
        val players: List<BombPlayer>,
        /** "Your turn!", or who has the bomb. */
        val headline: String,
        /** The last word or bang. */
        val event: String?,
        val last: BombEvent?,
        /** How this person takes part. */
        val role: Role,
        val typed: String,
        val isSending: Boolean,
        val problem: String?,
        val refusals: Int,
        /** For those who only watch. */
        val hint: String?,
    ) : WordBombContent

    data class Ended(val status: String, val scores: List<WordBombScore>) : WordBombContent

    enum class Role { HAS_BOMB, PLAYING, WATCHING }

    companion object {
        fun of(session: WordBombSession, followed: FollowedGame, uid: String, name: (String) -> String?): WordBombContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            val game = followed.game
            val bomb = game?.bomb
                ?: return if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
            val scores = WordBombTexts.scores(game.playedIds, bomb.wins, name)
            return when {
                game.isFinished -> Ended(WordBombTexts.result(scores), scores)
                bomb.now != null -> round(session, bomb, bomb.now, uid, name)
                else -> waiting(session, bomb, scores, uid, name)
            }
        }

        private val BombState.moment get() = BombMoment(turn, isBoom = last is BombEvent.Boom)

        private fun person(uid: String, own: String, name: (String) -> String?) = if (uid == own) "You" else GameTexts.name(name(uid))

        private fun waiting(
            session: WordBombSession,
            bomb: BombState,
            scores: List<WordBombScore>,
            uid: String,
            name: (String) -> String?,
        ) = Waiting(
            headline = WordBombTexts.roundWinner(bomb, uid, name),
            players = GameLobby.people(bomb.circle, uid, name),
            scores = scores.takeIf { bomb.wins.isNotEmpty() }.orEmpty(),
            action = when (bomb.host) {
                null -> "Start Round ${bomb.round + 1}"
                uid -> GameLobby.PLAY
                else -> null
            },
            canStart = (bomb.host == null || bomb.host == uid) && uid in bomb.circle && bomb.circle.size >= WordBomb.MIN_PLAYERS && !session.isStarting,
            hint = bomb.host?.let { GameLobby.hint(it, uid, bomb.circle.size, name) }
                ?: "Waiting for someone else to open the game…".takeIf { bomb.circle.size < WordBomb.MIN_PLAYERS },
            isStarting = session.isStarting,
            problem = session.problem,
            isFirst = bomb.round == 0,
            moment = bomb.moment,
        )

        private fun round(
            session: WordBombSession,
            bomb: BombState,
            turn: BombTurn,
            uid: String,
            name: (String) -> String?,
        ): Round {
            val role = when {
                turn.uid == uid -> Role.HAS_BOMB
                bomb.isAlive(uid) -> Role.PLAYING
                else -> Role.WATCHING
            }
            return Round(
                number = bomb.round,
                moment = bomb.moment,
                turn = turn,
                players = bomb.players.map {
                    BombPlayer(it, person(it, uid, name), lives = bomb.lives[it] ?: 0, hasBomb = it == turn.uid)
                },
                headline = if (role == Role.HAS_BOMB) "Your turn!" else "${GameTexts.name(name(turn.uid))} has the bomb",
                event = bomb.last?.let { WordBombTexts.event(it, bomb.lives[it.uid] ?: 0, uid, name) },
                last = bomb.last,
                role = role,
                typed = session.typed,
                isSending = session.isSending,
                problem = session.problem,
                refusals = session.refusals,
                hint = when {
                    role != Role.WATCHING -> null
                    uid !in bomb.circle -> "You're watching this round."
                    uid in bomb.players -> "You're out. You're back in when the next round starts."
                    else -> "You're watching. You're in when the next round starts."
                },
            )
        }
    }
}
