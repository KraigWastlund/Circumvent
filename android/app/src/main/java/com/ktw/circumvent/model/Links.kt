package com.ktw.circumvent.model

/** How hard a group is, easiest first, as the server numbers them. */
enum class LinksLevel(val symbol: String, val spoken: String) {
    YELLOW("🟨", "yellow"),
    GREEN("🟩", "green"),
    BLUE("🟦", "blue"),
    PURPLE("🟪", "purple"),
    ;

    companion object {
        /** From "0010": the group of each word of a try. Null for anything else. */
        fun row(value: Any?): List<LinksLevel>? = (value as? String)
            ?.mapNotNull { entries.getOrNull(it - '0') }
            ?.takeIf { it.size == Links.GROUP_SIZE && it.size == value.length }
    }
}

enum class LinksMark(val wire: String) {
    CORRECT("correct"),

    /** Three of the four belong together. */
    ONE_AWAY("oneAway"),
    WRONG("wrong"),
}

/** Four words the server has judged. */
data class LinksGuess(val words: List<String>, val mark: LinksMark)

/** What the four words have in common. "___" in the name is where they go. */
data class LinksGroup(val level: LinksLevel, val name: String, val words: List<String>)

/** The colors of someone's tries, without the words. */
typealias LinksPattern = List<List<LinksLevel>>

data class LinksResults(
    /** All four, easiest first. */
    val groups: List<LinksGroup>,
    val patterns: Map<String, LinksPattern>,
    /** How long everyone took. */
    val seconds: Map<String, Int>,
) : GameResults

/** How a game stands for this person, as the server says after joining and after every try. */
sealed interface LinksState {
    /** All tries so far, so a game goes on where it was left. */
    val guesses: List<LinksGuess>

    data class Playing(
        /** All 16, in the same order for everyone. */
        val words: List<String>,
        override val guesses: List<LinksGuess>,
        /** In the order they were found. */
        val found: List<LinksGroup>,
        /** How long ago this person started. It runs on while the game is closed. */
        val seconds: Int,
    ) : LinksState

    data class Done(
        override val guesses: List<LinksGuess>,
        val results: LinksResults,
        val isFinished: Boolean,
    ) : LinksState
}

/**
 * The rules and texts of Links that the app needs. The server has the puzzles and judges the
 * tries; see `firebase/functions/src/links.ts`.
 */
object Links {
    /** `kind` of such a game. */
    const val KIND = "links"
    const val NAME = "Four of a Kind"
    const val GROUP_SIZE = 4
    const val GROUP_COUNT = 4
    const val MAX_MISTAKES = 4

    fun found(pattern: LinksPattern): Int = pattern.count { it.distinct().size == 1 }

    fun mistakes(pattern: LinksPattern): Int = pattern.size - found(pattern)

    /** Best first: most groups, then fewest mistakes, then fastest. The same as in `linksWinnersOf` in `links.ts`. */
    fun ranking(results: LinksResults): Comparator<String> =
        compareByDescending<String> { found(results.patterns.getValue(it)) }
            .thenBy { mistakes(results.patterns.getValue(it)) }
            .thenBy { results.seconds[it] ?: 0 }

    /** In the order they finished. Several only when groups, mistakes and time are the same; nobody when nobody found a group. */
    fun winners(playedIds: List<String>, results: LinksResults): List<String> {
        val ranking = ranking(results)
        val ranked = playedIds.filter { uid -> results.patterns[uid]?.let(::found) ?: 0 > 0 }
        val best = ranked.minWithOrNull(ranking) ?: return emptyList()
        return ranked.filter { ranking.compare(it, best) == 0 }
    }

    /** "4/4". */
    fun points(pattern: LinksPattern): String = "${found(pattern)}/$GROUP_COUNT"

    /** What someone can send to others: the colors give no words away. */
    fun shareText(pattern: LinksPattern): String =
        "$NAME ${points(pattern)}\n\n" + pattern.joinToString("\n") { row -> row.joinToString("") { it.symbol } }
}
