package com.ktw.circumvent.model

/** The rules of Trivia that the app needs. The server scores the answers; see `firebase/functions/src/games.ts`. */
object Trivia {
    /** `kind` of such a game. */
    const val KIND = "trivia"
    const val NAME = "Trivia"
    const val QUESTIONS_PER_GAME = 10

    fun points(score: Int): String = "$score out of $QUESTIONS_PER_GAME"

    /** Everyone with the most right answers, in the order they played. Keep the same as `winnersOf` in `games.ts`. */
    fun winners(playedIds: List<String>, scores: Map<String, Int>): List<String> {
        val best = playedIds.mapNotNull { scores[it] }.maxOrNull() ?: return emptyList()
        return playedIds.filter { scores[it] == best }
    }
}

/** How hard a game is, chosen by whoever starts it. Keep the same as `LEVELS` in `games.ts`. */
enum class TriviaLevel(val wire: String, val label: String) {
    EASY("easy", "Easy"),
    MEDIUM("medium", "Medium"),
    HARD("hard", "Hard"),
    MIXED("mixed", "Mixed"),
    ;

    companion object {
        fun fromWire(value: Any?): TriviaLevel? = entries.firstOrNull { it.wire == value }
    }
}

data class TriviaQuestion(val text: String, val choices: List<String>)

/** @param answer Position of the right choice. */
data class AnsweredTriviaQuestion(val text: String, val choices: List<String>, val answer: Int)

/** The reply to Play: the questions, or the first result for someone who has played. */
sealed interface TriviaEntry {
    data class Questions(val questions: List<TriviaQuestion>) : TriviaEntry

    /** What someone gets for their answers. Asking again gives the same score and picks. */
    data class Played(
        val score: Int,
        val picks: List<Int>,
        val results: TriviaResults,
        val isFinished: Boolean,
    ) : TriviaEntry
}

/**
 * `gameStatus/trivia`: how many questions of each difficulty are loaded, and nothing about the
 * questions themselves. Written by `publish-trivia.mjs`.
 */
data class TriviaStatus(val easy: Int, val medium: Int, val hard: Int) {
    /** A game of any level can start. The same on iPhone (`TriviaStatus` in `ChatGame.swift`). */
    val isReady: Boolean get() = minOf(easy, medium, hard) >= Trivia.QUESTIONS_PER_GAME
}
