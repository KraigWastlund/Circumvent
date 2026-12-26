package com.ktw.circumvent.ui

import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GameKind
import com.ktw.circumvent.model.GameResults
import com.ktw.circumvent.model.GemBlitzResults
import com.ktw.circumvent.model.LinksResults
import com.ktw.circumvent.model.QuickDrawResults
import com.ktw.circumvent.model.SprintResults
import com.ktw.circumvent.model.SudokuResults
import com.ktw.circumvent.model.TriviaResults
import com.ktw.circumvent.model.WordGuessResults
import com.ktw.circumvent.model.WordHuntResults

/** One person in the scores of a game. */
sealed interface PlayerScore {
    val uid: String
    val name: String

    /** Beside the name. */
    val points: String

    /** Below the name. */
    val detail: String? get() = null
    val isWinner: Boolean

    /** The whole row for TalkBack. */
    val spoken: String
}

/** What every kind of game says. */
object GameTexts {
    const val NOBODY_PLAYED = "Nobody played this game"

    fun played(count: Int): String = when (count) {
        0 -> "Nobody has played yet"
        1 -> "1 person has played"
        else -> "$count people have played"
    }

    fun name(known: String?): String = known?.trim().orEmpty().ifEmpty { "Someone" }

    /** "Ann, Ben and Cat". */
    fun together(names: List<String>): String =
        if (names.size < 2) names.joinToString() else "${names.dropLast(1).joinToString(", ")} and ${names.last()}"
}

/** Everything a game's card in the thread shows. */
data class GameCardState(
    val status: String,
    /** Only once the game has ended. */
    val scores: List<PlayerScore> = emptyList(),
    /** What the button says; null without one. */
    val action: String? = null,
) {
    companion object {
        const val PLAY = "Play"
        const val JOIN = "Join"
        const val CONTINUE = "Continue"
        const val SEE_RESULTS = "See Results"

        fun of(kind: GameKind, followed: FollowedGame, uid: String, name: (String) -> String?): GameCardState {
            val game = followed.game
                ?: return GameCardState(if (followed.isUnavailable) "This game can't be opened right now" else "Loading…")
            game.bomb?.let { return WordBombTexts.card(game, it, uid, name) }
            val played = GameTexts.played(game.playedIds.size)
            return when {
                game.isFinished && game.playedIds.isEmpty() -> GameCardState(GameTexts.NOBODY_PLAYED, action = SEE_RESULTS)
                game.isFinished -> ended(game, followed.results, name)
                game.live != null -> GameCardState(QuickDrawTexts.card(game, uid), action = JOIN.takeIf { game.hasPlace(uid) })
                uid in game.playedIds -> GameCardState("$played. Waiting for the others.", action = SEE_RESULTS)
                // Trivia starts again at the first question.
                uid in game.playerIds && kind !is GameKind.TriviaGame -> GameCardState(played, action = CONTINUE)
                game.hasPlace(uid) -> GameCardState(played, action = PLAY)
                else -> GameCardState("$played. This game is full.")
            }
        }

        private fun ended(game: ChatGame, results: GameResults?, name: (String) -> String?): GameCardState {
            val (scores, status) = when (results) {
                is WordGuessResults ->
                    WordGuessTexts.scores(game.playedIds, results.patterns, name).let { it to WordGuessTexts.result(it) }
                is TriviaResults ->
                    TriviaTexts.scores(game.playedIds, results.scores, name).let { it to TriviaTexts.result(it) }
                is GemBlitzResults ->
                    GemBlitzTexts.scores(game.playedIds, results.scores, name).let { it to GemBlitzTexts.result(it) }
                is WordHuntResults ->
                    WordHuntTexts.scores(game.playedIds, results, name).let { it to WordHuntTexts.result(it) }
                is LinksResults ->
                    LinksTexts.scores(game.playedIds, results, name).let { it to LinksTexts.result(it) }
                is SprintResults ->
                    SprintTexts.scores(game.playedIds, results, name).let { it to SprintTexts.result(it) }
                is SudokuResults ->
                    SudokuTexts.scores(game.playedIds, results, name).let { it to SudokuTexts.result(it) }
                is QuickDrawResults ->
                    QuickDrawTexts.scores(game.playedIds, results.scores, name).let { it to QuickDrawTexts.result(it) }
                null -> emptyList<PlayerScore>() to null
            }
            return GameCardState(status?.takeIf { scores.isNotEmpty() } ?: "This game has ended", scores, SEE_RESULTS)
        }
    }
}
