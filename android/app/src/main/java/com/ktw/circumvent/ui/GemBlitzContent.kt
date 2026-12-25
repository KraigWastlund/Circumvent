package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.GemBlitzResults
import com.ktw.circumvent.model.GemBoard
import com.ktw.circumvent.model.TodaysGame

/** One person's score in Gem Blitz. */
data class GemBlitzScore(
    override val uid: String,
    override val name: String,
    val score: Int,
    override val isWinner: Boolean,
) : PlayerScore {
    override val points: String get() = GemBlitz.number(score)
    override val spoken: String get() = "$name, ${GemBlitzTexts.points(score)}" + if (isWinner) ", winner" else ""
}

object GemBlitzTexts {
    fun points(score: Int): String = "${GemBlitz.number(score)} points"

    /** Everyone who has played, highest first; the same scores in the order they finished. */
    fun scores(playedIds: List<String>, scores: Map<String, Int>, name: (String) -> String?): List<GemBlitzScore> {
        val winners = GemBlitz.winners(playedIds, scores)
        return playedIds
            .mapNotNull { uid -> scores[uid]?.let { GemBlitzScore(uid, GameTexts.name(name(uid)), it, uid in winners) } }
            .sortedByDescending { it.score }
    }

    /** "Logan won Gem Blitz with 4,520 points", as in the notification; see `gemResultText` in `gemBlitz.ts`. */
    fun result(scores: List<GemBlitzScore>): String {
        val winners = scores.filter { it.isWinner }
        val points = points(winners.firstOrNull()?.score ?: return GameTexts.NOBODY_PLAYED)
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won Gem Blitz with $points" else "$names tied at Gem Blitz with $points"
    }
}

/** What the screen of a game of Gem Blitz shows. */
sealed interface GemBlitzContent {
    data object Loading : GemBlitzContent

    data class Message(val text: String) : GemBlitzContent

    data class Ready(
        /** Why this game opened instead of a new one. */
        val notice: String?,
        val played: String,
        val canPlay: Boolean,
        /** "Play" or "Continue". */
        val action: String,
        val isJoining: Boolean,
        val problem: String?,
    ) : GemBlitzContent

    data class Board(
        val board: GemBoard,
        val score: Int,
        val movesLeft: Int,
        val motion: GemMotion?,
        val canMove: Boolean,
    ) : GemBlitzContent

    data object Sending : GemBlitzContent

    data class SendFailed(val why: String) : GemBlitzContent

    data class Results(
        val notice: String?,
        /** "You scored 4,520 points"; null when this person wasn't done. */
        val own: String?,
        /** Who won, or how many have played so far. */
        val status: String,
        val scores: List<GemBlitzScore>,
    ) : GemBlitzContent

    companion object {
        fun of(session: GemBlitzSession, followed: FollowedGame, uid: String, name: (String) -> String?): GemBlitzContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            return when (session.phase) {
                GemBlitzSession.Phase.PLAYING ->
                    Board(session.board, session.score, session.movesLeft, session.motion, session.canMove)
                GemBlitzSession.Phase.SENDING -> session.problem?.let { SendFailed(it) } ?: Sending
                GemBlitzSession.Phase.RESULTS -> results(session, followed, name)
                GemBlitzSession.Phase.READY, GemBlitzSession.Phase.JOINING -> {
                    val game = followed.game
                    when {
                        game == null -> if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                        followed.canReadResults(uid) -> results(session, followed, name)
                        // Getting back to a game needs no Play.
                        followed.isPlaying(uid) && session.phase == GemBlitzSession.Phase.JOINING -> Loading
                        else -> Ready(
                            notice = session.today?.message(GemBlitz.NAME),
                            played = GameTexts.played(game.playedIds.size),
                            canPlay = game.hasPlace(uid),
                            action = if (followed.isPlaying(uid)) GameCardState.CONTINUE else GameCardState.PLAY,
                            isJoining = session.phase == GemBlitzSession.Phase.JOINING,
                            problem = session.problem,
                        )
                    }
                }
            }
        }

        /** From this person's own result, the stored results, or both. The stored ones have the newest scores. */
        private fun results(session: GemBlitzSession, followed: FollowedGame, name: (String) -> String?): GemBlitzContent {
            val own = session.own
            val stored = followed.results as? GemBlitzResults
            if (own == null && stored == null) {
                return if (followed.isUnavailable || followed.areResultsUnavailable) {
                    Message("The results can't be opened right now.")
                } else {
                    Loading
                }
            }
            // Right after sending, the two can each know of someone the other doesn't have yet.
            val points = own?.results?.scores.orEmpty() + stored?.scores.orEmpty()
            val game = followed.game ?: ChatGame()
            val scores = GemBlitzTexts.scores(game.playedIds + (points.keys - game.playedIds.toSet()).sorted(), points, name)
            val isFinished = game.isFinished || own?.isFinished == true
            return Results(
                // Not after playing it just now.
                notice = session.notice ?: session.today?.takeIf { it == TodaysGame.PLAYED }?.message(GemBlitz.NAME),
                own = own?.let { "You scored ${GemBlitzTexts.points(it.score)}" },
                status = if (isFinished) {
                    GemBlitzTexts.result(scores)
                } else {
                    "${GameTexts.played(scores.size)}. The winner shows here when the game ends."
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
            )
        }
    }
}
