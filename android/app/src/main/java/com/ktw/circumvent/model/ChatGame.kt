package com.ktw.circumvent.model

/**
 * The game that a message is the card of. The game has the message's id. Null for a kind this app
 * can't play, such as Trivia: such a message shows its text.
 */
enum class GameKind(val wire: String) {
    WORD_GUESS(WordGuess.KIND),
    ;

    companion object {
        fun fromWire(value: Any?): GameKind? = entries.firstOrNull { it.wire == value }
    }
}

/** `chats/{chatId}/games/{gameId}`: who has a place and who is done. */
data class ChatGame(
    val isFinished: Boolean = false,
    val playerIds: List<String> = emptyList(),
    /** In the order they finished. */
    val playedIds: List<String> = emptyList(),
) {
    /** Whether this person has a place, or can still take one. */
    fun hasPlace(uid: String): Boolean = uid in playerIds || playerIds.size < MAX_PLAYERS

    companion object {
        /** Room for a whole chat. The same as `MAX_PLAYERS` in `games.ts`. */
        const val MAX_PLAYERS = 16
    }
}

/** `results/current` of a game of Word Guess, once this person may read it. */
data class WordGuessResults(val word: String, val patterns: Map<String, GuessPattern>)

/** How a game stands for this person, as the server says after joining and after every guess. */
sealed interface WordGuessState {
    /** All guesses so far, so a game goes on where it was left. */
    val guesses: List<JudgedGuess>

    data class Playing(override val guesses: List<JudgedGuess>) : WordGuessState

    data class Done(
        override val guesses: List<JudgedGuess>,
        val results: WordGuessResults,
        val isFinished: Boolean,
    ) : WordGuessState
}

/** What is known about one game right now. */
data class FollowedGame(
    /** Null while it loads. */
    val game: ChatGame? = null,
    /** Null until this person may read them. */
    val results: WordGuessResults? = null,
    /** The game can't be read. It is retried. */
    val isUnavailable: Boolean = false,
    /** The game can be read, but its results can't. */
    val areResultsUnavailable: Boolean = false,
) {
    fun hasPlayed(uid: String): Boolean = game != null && uid in game.playedIds

    /** Someone who stopped halfway and can go on. */
    fun isPlaying(uid: String): Boolean =
        game != null && !game.isFinished && uid in game.playerIds && uid !in game.playedIds

    /** Not before: the server refuses, so nobody sees the word early. */
    fun canReadResults(uid: String): Boolean = game?.isFinished == true || hasPlayed(uid)
}
