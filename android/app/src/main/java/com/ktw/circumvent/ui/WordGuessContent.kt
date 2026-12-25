package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GuessPattern
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.WordGuess

/** One person in the scores of a game. */
data class PlayerScore(val uid: String, val name: String, val pattern: GuessPattern, val isWinner: Boolean) {
    /** "3/6" or "X/6". */
    val points: String get() = WordGuess.points(pattern)

    val spoken: String
        get() {
            val how = if (WordGuess.isSolved(pattern)) "found the word in ${WordGuessTexts.guesses(pattern.size)}" else "didn't find the word"
            return "$name $how" + if (isWinner) ", winner" else ""
        }
}

object WordGuessTexts {
    const val NOBODY_PLAYED = "Nobody played this game"
    const val NOBODY_FOUND_IT = "Nobody found the word in Word Guess"

    fun played(count: Int): String = when (count) {
        0 -> "Nobody has played yet"
        1 -> "1 person has played"
        else -> "$count people have played"
    }

    fun guesses(count: Int): String = if (count == 1) "1 guess" else "$count guesses"

    /** Everyone who is done: who found the word first, those with the fewest guesses on top. */
    fun scores(playedIds: List<String>, patterns: Map<String, GuessPattern>, name: (String) -> String?): List<PlayerScore> {
        val winners = WordGuess.winners(playedIds, patterns)
        return playedIds
            .mapNotNull { uid ->
                val pattern = patterns[uid] ?: return@mapNotNull null
                PlayerScore(uid, name(uid)?.trim().orEmpty().ifEmpty { "Someone" }, pattern, uid in winners)
            }
            .sortedWith(compareByDescending<PlayerScore> { WordGuess.isSolved(it.pattern) }.thenBy { it.pattern.size })
    }

    /** "Ann won Word Guess in 3 guesses", as in the notification; see `wordResultText` in `wordGuess.ts`. */
    fun result(scores: List<PlayerScore>): String {
        val winners = scores.filter { it.isWinner }
        val count = guesses(winners.firstOrNull()?.pattern?.size ?: return NOBODY_FOUND_IT)
        val names = winners.map { it.name }
        return if (names.size == 1) {
            "${names.single()} won Word Guess in $count"
        } else {
            "${names.dropLast(1).joinToString(", ")} and ${names.last()} tied at Word Guess with $count"
        }
    }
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
        const val CONTINUE = "Continue"
        const val SEE_RESULTS = "See Results"

        fun of(followed: FollowedGame, uid: String, name: (String) -> String?): GameCardState {
            val game = followed.game
                ?: return GameCardState(if (followed.isUnavailable) "This game can't be opened right now" else "Loading…")
            val played = WordGuessTexts.played(game.playedIds.size)
            return when {
                game.isFinished && game.playedIds.isEmpty() -> GameCardState(WordGuessTexts.NOBODY_PLAYED, action = SEE_RESULTS)
                game.isFinished -> {
                    val scores = WordGuessTexts.scores(game.playedIds, followed.results?.patterns.orEmpty(), name)
                    val status = if (scores.isEmpty()) "This game has ended" else WordGuessTexts.result(scores)
                    GameCardState(status, scores, SEE_RESULTS)
                }
                uid in game.playedIds -> GameCardState("$played. Waiting for the others.", action = SEE_RESULTS)
                uid in game.playerIds -> GameCardState(played, action = CONTINUE)
                game.hasPlace(uid) -> GameCardState(played, action = PLAY)
                else -> GameCardState("$played. This game is full.")
            }
        }
    }
}

/** What the game's screen shows. */
sealed interface WordGuessContent {
    data object Loading : WordGuessContent

    data class Message(val text: String) : WordGuessContent

    data class Ready(
        val played: String,
        val canPlay: Boolean,
        /** "Play" or "Continue". */
        val action: String,
        val isJoining: Boolean,
        val problem: String?,
    ) : WordGuessContent

    data class Board(
        val guesses: List<JudgedGuess>,
        val typed: String,
        val isSending: Boolean,
        val problem: String?,
        val refusals: Int,
        val isEnabled: Boolean,
    ) : WordGuessContent

    data class Results(
        val notice: String?,
        /** "You found the word: 3/6"; null when this person wasn't done. */
        val own: String?,
        val word: String,
        /** This person's guesses, with their letters. */
        val guesses: List<JudgedGuess>,
        /** Who won, or how many have played so far. */
        val status: String,
        val scores: List<PlayerScore>,
    ) : WordGuessContent

    companion object {
        fun of(session: WordGuessSession, followed: FollowedGame, uid: String, name: (String) -> String?): WordGuessContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            return when (session.phase) {
                WordGuessSession.Phase.GUESSING, WordGuessSession.Phase.REVEALING -> Board(
                    session.guesses, session.typed, session.isSending, session.problem, session.refusals, session.canType,
                )
                WordGuessSession.Phase.RESULTS -> results(session, followed, name)
                WordGuessSession.Phase.READY, WordGuessSession.Phase.JOINING -> {
                    val game = followed.game
                    when {
                        game == null -> if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                        followed.canReadResults(uid) -> results(session, followed, name)
                        // Getting back to a game needs no Play.
                        followed.isPlaying(uid) && session.phase == WordGuessSession.Phase.JOINING -> Loading
                        else -> Ready(
                            played = WordGuessTexts.played(game.playedIds.size),
                            canPlay = game.hasPlace(uid),
                            action = if (followed.isPlaying(uid)) GameCardState.CONTINUE else GameCardState.PLAY,
                            isJoining = session.phase == WordGuessSession.Phase.JOINING,
                            problem = session.problem,
                        )
                    }
                }
            }
        }

        /**
         * From this person's own result, the stored results, or both. The stored ones have the
         * newest scores, and only the own result has the person's guesses.
         */
        private fun results(session: WordGuessSession, followed: FollowedGame, name: (String) -> String?): WordGuessContent {
            val done = session.done
            val results = followed.results ?: done?.results
                ?: return if (followed.isUnavailable || followed.areResultsUnavailable) {
                    Message("The results can't be opened right now.")
                } else {
                    Loading
                }
            // Right after the last guess, the two can each know of someone the other doesn't have yet.
            val patterns = done?.results?.patterns.orEmpty() + results.patterns
            val game = followed.game ?: ChatGame()
            val scores = WordGuessTexts.scores(game.playedIds + (patterns.keys - game.playedIds.toSet()).sorted(), patterns, name)
            val isFinished = game.isFinished || done?.isFinished == true
            val ownPattern = done?.guesses?.map { it.marks }
            return Results(
                notice = session.notice,
                own = ownPattern?.let {
                    (if (WordGuess.isSolved(it)) "You found the word: " else "You didn't find the word: ") + WordGuess.points(it)
                },
                word = results.word,
                guesses = done?.guesses.orEmpty(),
                status = when {
                    !isFinished -> "${WordGuessTexts.played(scores.size)}. The winner shows here when the game ends."
                    scores.isEmpty() -> WordGuessTexts.NOBODY_PLAYED
                    else -> WordGuessTexts.result(scores)
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
            )
        }
    }
}
