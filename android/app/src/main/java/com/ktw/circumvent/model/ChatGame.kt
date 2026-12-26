package com.ktw.circumvent.model

/** The sections of the game menu, in its order. */
enum class GameCategory(val label: String) {
    /** Everyone plays at the same time. */
    LIVE("Live"),

    /** Each plays in their own time, within a day. */
    DAILY("Daily"),
}

/**
 * The game that a message is the card of. The game has the message's id. A message with a kind or
 * level this app doesn't know has none, and shows its text.
 */
sealed interface GameKind {
    /** `kind` in the card, the game and the request to start one. */
    val wire: String

    /** For the chat list. */
    val name: String

    /** For the card and the game's screens. */
    val title: String get() = name

    /** Where the game menu has it. */
    val category: GameCategory

    data object WordGuessGame : GameKind {
        override val wire = WordGuess.KIND
        override val name = WordGuess.NAME
        override val category = GameCategory.DAILY
    }

    data class TriviaGame(val level: TriviaLevel) : GameKind {
        override val wire = Trivia.KIND
        override val name = Trivia.NAME
        override val category = GameCategory.DAILY
        override val title = "${level.label} ${Trivia.NAME}"
    }

    data object GemBlitzGame : GameKind {
        override val wire = GemBlitz.KIND
        override val name = GemBlitz.NAME
        override val category = GameCategory.DAILY
    }

    data object WordHuntGame : GameKind {
        override val wire = WordHunt.KIND
        override val name = WordHunt.NAME
        override val category = GameCategory.DAILY
    }

    data object LinksGame : GameKind {
        override val wire = Links.KIND
        override val name = Links.NAME
        override val category = GameCategory.DAILY
    }

    data object SprintGame : GameKind {
        override val wire = Sprint2048.KIND
        override val name = Sprint2048.NAME
        override val category = GameCategory.DAILY
    }

    data object SudokuGame : GameKind {
        override val wire = SudokuMini.KIND
        override val name = SudokuMini.NAME
        override val category = GameCategory.DAILY
    }

    data object WordBombGame : GameKind {
        override val wire = WordBomb.KIND
        override val name = WordBomb.NAME
        override val category = GameCategory.LIVE
    }

    data object QuickDrawGame : GameKind {
        override val wire = QuickDraw.KIND
        override val name = QuickDraw.NAME
        override val category = GameCategory.LIVE
    }

    companion object {
        /** Every game that can be started, in the order of the menu within a category. Trivia is there once for each level. */
        val all: List<GameKind>
            get() = TriviaLevel.entries.map(::TriviaGame) +
                listOf(WordGuessGame, GemBlitzGame, WordHuntGame, LinksGame, SprintGame, SudokuGame, WordBombGame, QuickDrawGame)
    }
}

/** `chats/{chatId}/games/{gameId}`: who has a place and who is done. */
data class ChatGame(
    val isFinished: Boolean = false,
    val playerIds: List<String> = emptyList(),
    /** In the order they finished. */
    val playedIds: List<String> = emptyList(),
    /** Only in Word Bomb, which everyone plays at the same time. */
    val bomb: BombState? = null,
    /** Only in Quick Draw. */
    val live: DrawLive? = null,
) {
    /** Whether this person has a place, or can still take one. */
    fun hasPlace(uid: String): Boolean = uid in playerIds || playerIds.size < MAX_PLAYERS

    companion object {
        /** Room for a whole chat. The same as `MAX_PLAYERS` in `games.ts`. */
        const val MAX_PLAYERS = 16
    }
}

/** `results/current` of a game, once this person may read it. */
sealed interface GameResults

data class WordGuessResults(val word: String, val patterns: Map<String, GuessPattern>) : GameResults

data class TriviaResults(val questions: List<AnsweredTriviaQuestion>, val scores: Map<String, Int>) : GameResults

data class GemBlitzResults(val scores: Map<String, Int>) : GameResults

/** @param bestWords The longest word of everyone who found one. */
data class WordHuntResults(val scores: Map<String, Int>, val bestWords: Map<String, String>) : GameResults

/** @param topTiles The highest tile of everyone who has played. */
data class SprintResults(val scores: Map<String, Int>, val topTiles: Map<String, Int>) : GameResults

/** @param rounds How many there were. */
data class QuickDrawResults(val scores: Map<String, Int>, val rounds: Int) : GameResults

/** What starting a game gave: its id, and how it stands when it isn't a new one. */
data class StartedGame(val gameId: String, val today: TodaysGame? = null)

/**
 * A chat has one game a day of every kind but Trivia and Quick Draw, the same for everyone. This is how
 * today's stands for someone who asked for a new one. The texts are the same as on iPhone.
 */
enum class TodaysGame(val wire: String) {
    /** They can still play it. */
    STARTED("started"),

    /** They are done with it, or it has ended. */
    PLAYED("played"),
    ;

    /** @param name Of the kind of game. */
    fun message(name: String): String = when (this) {
        STARTED -> "Today's $name is already in this chat."
        PLAYED -> "Today's $name is already played — come back tomorrow."
    }
}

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
    val results: GameResults? = null,
    /** The game can't be read. It is retried. */
    val isUnavailable: Boolean = false,
    /** The game can be read, but its results can't. */
    val areResultsUnavailable: Boolean = false,
) {
    fun hasPlayed(uid: String): Boolean = game != null && uid in game.playedIds

    /** Someone who stopped halfway and can go on. */
    fun isPlaying(uid: String): Boolean =
        game != null && !game.isFinished && uid in game.playerIds && uid !in game.playedIds

    /**
     * Not before: the server refuses, so nobody sees an answer early. Word Bomb has none, and until
     * Quick Draw ends, everything is in the game itself.
     */
    fun canReadResults(uid: String): Boolean =
        game?.bomb == null && (game?.isFinished == true || (hasPlayed(uid) && game?.live == null))
}
