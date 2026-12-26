package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.Sprint2048
import com.ktw.circumvent.model.SprintBoard
import com.ktw.circumvent.model.SprintResults
import com.ktw.circumvent.model.TodaysGame

/** One person's score in 2048 Sprint, with the highest tile they reached. */
data class SprintScore(
    override val uid: String,
    override val name: String,
    val score: Int,
    /** Null when it isn't known. */
    val topTile: Int?,
    override val isWinner: Boolean,
) : PlayerScore {
    override val points: String get() = GemBlitz.number(score)
    override val spoken: String
        get() = "$name, ${GemBlitzTexts.points(score)}" +
            (topTile?.let { ", highest tile $it" } ?: "") + (if (isWinner) ", winner" else "")
}

object SprintTexts {
    /** Everyone who has played, highest first; the same scores in the order they finished. */
    fun scores(playedIds: List<String>, results: SprintResults, name: (String) -> String?): List<SprintScore> {
        val winners = GemBlitz.winners(playedIds, results.scores)
        return playedIds.mapNotNull { uid ->
            val score = results.scores[uid] ?: return@mapNotNull null
            SprintScore(uid, GameTexts.name(name(uid)), score, results.topTiles[uid], uid in winners)
        }.sortedByDescending { it.score }
    }

    /** "Logan won 2048 Sprint with 4,520 points", as in the notification; see `sprintResultText` in `sprint2048.ts`. */
    fun result(scores: List<SprintScore>): String {
        val winners = scores.filter { it.isWinner }
        val points = GemBlitzTexts.points(winners.firstOrNull()?.score ?: return GameTexts.NOBODY_PLAYED)
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won 2048 Sprint with $points" else "$names tied at 2048 Sprint with $points"
    }

    /** The board for TalkBack: "Row 1: 2, empty, 4, 8. Row 2: …". */
    fun spoken(board: SprintBoard): String = board.chunked(Sprint2048.BOARD_SIZE).withIndex().joinToString(" ") { (row, tiles) ->
        "Row ${row + 1}: ${tiles.joinToString { if (it == 0) "empty" else it.toString() }}."
    }
}

/** What the screen of a game of 2048 Sprint shows. */
sealed interface SprintContent {
    data object Loading : SprintContent

    data class Message(val text: String) : SprintContent

    data class Ready(
        /** Why this game opened instead of a new one. */
        val notice: String?,
        val played: String,
        val canPlay: Boolean,
        /** "Play" or "Continue". */
        val action: String,
        val isJoining: Boolean,
        val problem: String?,
    ) : SprintContent

    data class Board(
        val board: SprintBoard,
        val score: Int,
        val secondsLeft: Int,
        val motion: SprintMotion?,
        /** No move is left. */
        val isStuck: Boolean,
    ) : SprintContent

    data object Sending : SprintContent

    data class SendFailed(val why: String) : SprintContent

    data class Results(
        val notice: String?,
        /** "You scored 3,100 points"; null when this person wasn't done. */
        val own: String?,
        /** Who won, or how many have played so far. */
        val status: String,
        val scores: List<SprintScore>,
    ) : SprintContent

    companion object {
        fun of(session: SprintSession, followed: FollowedGame, uid: String, name: (String) -> String?): SprintContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            return when (session.phase) {
                SprintSession.Phase.PLAYING, SprintSession.Phase.STUCK -> Board(
                    session.board, session.score, session.secondsLeft, session.motion,
                    isStuck = session.phase == SprintSession.Phase.STUCK,
                )
                SprintSession.Phase.SENDING -> session.problem?.let { SendFailed(it) } ?: Sending
                SprintSession.Phase.RESULTS -> results(session, followed, name)
                SprintSession.Phase.READY, SprintSession.Phase.JOINING -> {
                    val game = followed.game
                    val isJoining = session.phase == SprintSession.Phase.JOINING
                    when {
                        game == null -> if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                        followed.canReadResults(uid) -> results(session, followed, name)
                        // Getting back to a game needs no Play.
                        followed.isPlaying(uid) && isJoining -> Loading
                        else -> Ready(
                            notice = session.today?.message(Sprint2048.NAME),
                            played = GameTexts.played(game.playedIds.size),
                            canPlay = game.hasPlace(uid),
                            action = if (followed.isPlaying(uid)) GameCardState.CONTINUE else GameCardState.PLAY,
                            isJoining = isJoining,
                            problem = session.problem,
                        )
                    }
                }
            }
        }

        /** From this person's own result, the stored results, or both. The stored ones have the newest scores. */
        private fun results(session: SprintSession, followed: FollowedGame, name: (String) -> String?): SprintContent {
            val own = session.own
            val stored = followed.results as? SprintResults
            if (own == null && stored == null) {
                return if (followed.isUnavailable || followed.areResultsUnavailable) {
                    Message("The results can't be opened right now.")
                } else {
                    Loading
                }
            }
            // Right after sending, the two can each know of someone the other doesn't have yet.
            val all = SprintResults(
                scores = own?.results?.scores.orEmpty() + stored?.scores.orEmpty(),
                topTiles = own?.results?.topTiles.orEmpty() + stored?.topTiles.orEmpty(),
            )
            val game = followed.game ?: ChatGame()
            val scores = SprintTexts.scores(game.playedIds + (all.scores.keys - game.playedIds.toSet()).sorted(), all, name)
            val isFinished = game.isFinished || own?.isFinished == true
            return Results(
                // Not after playing it just now.
                notice = session.notice ?: session.today?.takeIf { it == TodaysGame.PLAYED }?.message(Sprint2048.NAME),
                own = own?.let { "You scored ${GemBlitzTexts.points(it.score)}" },
                status = if (isFinished) {
                    SprintTexts.result(scores)
                } else {
                    "${GameTexts.played(scores.size)}. The winner shows here when the game ends."
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
            )
        }
    }
}
