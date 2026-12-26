package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.SudokuGame
import com.ktw.circumvent.model.SudokuMini
import com.ktw.circumvent.model.SudokuResults
import com.ktw.circumvent.model.TodaysGame

/** One person's score in Sudoku Mini. */
data class SudokuScore(
    override val uid: String,
    override val name: String,
    /** With the penalties. */
    val seconds: Int,
    val mistakes: Int,
    val hints: Int,
    override val isWinner: Boolean,
) : PlayerScore {
    /** "1:55". */
    override val points: String get() = LinksTexts.time(seconds)
    override val detail: String get() = SudokuTexts.detail(mistakes, hints)
    override val spoken: String
        get() = "$name, ${LinksTexts.spokenTime(seconds)}, ${detail.replaceFirstChar { it.lowercaseChar() }}" +
            if (isWinner) ", winner" else ""
}

object SudokuTexts {
    /** "1 mistake, 2 hints". */
    fun detail(mistakes: Int, hints: Int): String {
        val asked = when (hints) {
            0 -> ""
            1 -> ", 1 hint"
            else -> ", $hints hints"
        }
        return (LinksTexts.mistakes(mistakes) + asked).replaceFirstChar { it.uppercaseChar() }
    }

    /** Everyone who has played, fastest first; the same times in the order they finished. */
    fun scores(playedIds: List<String>, results: SudokuResults, name: (String) -> String?): List<SudokuScore> {
        val winners = SudokuMini.winners(playedIds, results.seconds)
        return playedIds.mapNotNull { uid ->
            SudokuScore(
                uid = uid,
                name = GameTexts.name(name(uid)),
                seconds = results.seconds[uid] ?: return@mapNotNull null,
                mistakes = results.mistakes[uid] ?: 0,
                hints = results.hints[uid] ?: 0,
                isWinner = uid in winners,
            )
        }.sortedBy { it.seconds }
    }

    /** "Ann won Sudoku Mini in 1:55", as in the notification; see `sudokuResultText` in `sudokuMini.ts`. */
    fun result(scores: List<SudokuScore>): String {
        val winners = scores.filter { it.isWinner }
        val time = winners.firstOrNull()?.points ?: return GameTexts.NOBODY_PLAYED
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won Sudoku Mini in $time" else "$names tied at Sudoku Mini in $time"
    }

    /** A cell for TalkBack: "Row 1, column 2, 4, wrong". */
    fun spoken(game: SudokuGame, cell: Int): String {
        val notes = game.notes[cell]
        val content = when {
            game.isWrong(cell) -> "${game.digits[cell]}, wrong"
            game.digits[cell] != 0 -> game.digits[cell].toString()
            notes.isNotEmpty() -> "empty, notes ${notes.sorted().joinToString(" ")}"
            else -> "empty"
        }
        return "Row ${cell / SudokuMini.SIZE + 1}, column ${cell % SudokuMini.SIZE + 1}, $content"
    }
}

/** What the screen of a game of Sudoku Mini shows. */
sealed interface SudokuContent {
    data object Loading : SudokuContent

    data class Message(val text: String) : SudokuContent

    data class Ready(
        /** Why this game opened instead of a new one. */
        val notice: String?,
        val played: String,
        val canPlay: Boolean,
        /** "Play" or "Continue". */
        val action: String,
        val isJoining: Boolean,
        val problem: String?,
    ) : SudokuContent

    data class Board(
        val game: SudokuGame,
        val selected: Int?,
        val isNoting: Boolean,
        /** With the penalties so far. */
        val seconds: Int,
        val message: String?,
        /** The board is full and right, and on its way to the server. */
        val isSolved: Boolean,
    ) : SudokuContent {
        /** Something can go in the selected cell. */
        val canEnter: Boolean get() = !isSolved && selected != null && game.isOpen(selected)
        val canErase: Boolean get() = !isSolved && selected != null && game.canErase(selected)
        val canUndo: Boolean get() = !isSolved && game.canUndo
    }

    data class SendFailed(val why: String) : SudokuContent

    data class Results(
        val notice: String?,
        /** "You solved it in 1:55"; null when this person wasn't done. */
        val own: String?,
        /** "1 mistake, 2 hints". */
        val ownDetail: String?,
        /** Who won, or how many have played so far. */
        val status: String,
        val scores: List<SudokuScore>,
        val solution: SudokuGame,
    ) : SudokuContent

    companion object {
        fun of(session: SudokuSession, followed: FollowedGame, uid: String, name: (String) -> String?): SudokuContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            return when (session.phase) {
                SudokuSession.Phase.PLAYING, SudokuSession.Phase.SENDING -> {
                    val game = session.game ?: return Loading
                    session.problem?.let { return SendFailed(it) }
                    Board(
                        game, session.selected, session.isNoting, session.seconds + game.penalty, session.message,
                        isSolved = session.phase == SudokuSession.Phase.SENDING,
                    )
                }
                SudokuSession.Phase.RESULTS -> results(session, followed, uid, name)
                SudokuSession.Phase.READY, SudokuSession.Phase.JOINING -> {
                    val game = followed.game
                    val isJoining = session.phase == SudokuSession.Phase.JOINING
                    when {
                        game == null -> if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                        followed.canReadResults(uid) -> results(session, followed, uid, name)
                        // Getting back to a game needs no Play.
                        followed.isPlaying(uid) && isJoining -> Loading
                        else -> Ready(
                            notice = session.today?.message(SudokuMini.NAME),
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

        /** From this person's own result, the stored results, or both. The stored ones have the newest times. */
        private fun results(session: SudokuSession, followed: FollowedGame, uid: String, name: (String) -> String?): SudokuContent {
            val own = session.own?.results
            val stored = followed.results as? SudokuResults
            val known = stored ?: own
                ?: return if (followed.isUnavailable || followed.areResultsUnavailable) {
                    Message("The results can't be opened right now.")
                } else {
                    Loading
                }
            // Right after sending, the two can each know of someone the other doesn't have yet.
            val all = known.copy(
                seconds = own?.seconds.orEmpty() + stored?.seconds.orEmpty(),
                mistakes = own?.mistakes.orEmpty() + stored?.mistakes.orEmpty(),
                hints = own?.hints.orEmpty() + stored?.hints.orEmpty(),
            )
            val game = followed.game ?: ChatGame()
            val scores = SudokuTexts.scores(game.playedIds + (all.seconds.keys - game.playedIds.toSet()).sorted(), all, name)
            val isFinished = game.isFinished || session.own?.isFinished == true
            val mine = scores.firstOrNull { it.uid == uid }
            return Results(
                // Not after playing it just now.
                notice = session.notice ?: session.today?.takeIf { it == TodaysGame.PLAYED }?.message(SudokuMini.NAME),
                own = mine?.let { "You solved it in ${it.points}" },
                ownDetail = mine?.detail,
                status = if (isFinished) {
                    SudokuTexts.result(scores)
                } else {
                    "${GameTexts.played(scores.size)}. The winner shows here when the game ends."
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
                solution = SudokuGame(all.puzzle, all.solution, digits = all.solution),
            )
        }
    }
}
