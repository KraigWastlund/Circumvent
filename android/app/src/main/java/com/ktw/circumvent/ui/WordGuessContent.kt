package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GuessPattern
import com.ktw.circumvent.model.JudgedGuess
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.WordGuess
import com.ktw.circumvent.model.WordGuessResults

/** One person's score in Word Guess. */
data class WordGuessScore(
    override val uid: String,
    override val name: String,
    val pattern: GuessPattern,
    override val isWinner: Boolean,
) : PlayerScore {
    /** "3/6" or "X/6". */
    override val points: String get() = WordGuess.points(pattern)

    override val spoken: String
        get() {
            val how = if (WordGuess.isSolved(pattern)) "found the word in ${WordGuessTexts.guesses(pattern.size)}" else "didn't find the word"
            return "$name $how" + if (isWinner) ", winner" else ""
        }
}

object WordGuessTexts {
    const val NOBODY_FOUND_IT = "Nobody found the word in Daily Word"

    fun guesses(count: Int): String = if (count == 1) "1 guess" else "$count guesses"

    /** Everyone who is done: who found the word first, those with the fewest guesses on top. */
    fun scores(playedIds: List<String>, patterns: Map<String, GuessPattern>, name: (String) -> String?): List<WordGuessScore> {
        val winners = WordGuess.winners(playedIds, patterns)
        return playedIds
            .mapNotNull { uid -> patterns[uid]?.let { WordGuessScore(uid, GameTexts.name(name(uid)), it, uid in winners) } }
            .sortedWith(compareByDescending<WordGuessScore> { WordGuess.isSolved(it.pattern) }.thenBy { it.pattern.size })
    }

    /** "Ann won Daily Word in 3 guesses", as in the notification; see `wordResultText` in `wordGuess.ts`. */
    fun result(scores: List<WordGuessScore>): String {
        val winners = scores.filter { it.isWinner }
        val count = guesses(winners.firstOrNull()?.pattern?.size ?: return NOBODY_FOUND_IT)
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won Daily Word in $count" else "$names tied at Daily Word with $count"
    }
}

/** What the screen of a game of Word Guess shows. */
sealed interface WordGuessContent {
    data object Loading : WordGuessContent

    data class Message(val text: String) : WordGuessContent

    data class Ready(
        /** Why this game opened instead of a new one. */
        val notice: String?,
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
        val scores: List<WordGuessScore>,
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
                            notice = session.today?.message(WordGuess.NAME),
                            played = GameTexts.played(game.playedIds.size),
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
            val results = followed.results as? WordGuessResults ?: done?.results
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
                // Not after playing it just now.
                notice = session.notice ?: session.today?.takeIf { it == TodaysGame.PLAYED }?.message(WordGuess.NAME),
                own = ownPattern?.let {
                    (if (WordGuess.isSolved(it)) "You found the word: " else "You didn't find the word: ") + WordGuess.points(it)
                },
                word = results.word,
                guesses = done?.guesses.orEmpty(),
                status = when {
                    !isFinished -> "${GameTexts.played(scores.size)}. The winner shows here when the game ends."
                    scores.isEmpty() -> GameTexts.NOBODY_PLAYED
                    else -> WordGuessTexts.result(scores)
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
            )
        }
    }
}
