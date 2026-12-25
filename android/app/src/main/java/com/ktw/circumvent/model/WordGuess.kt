package com.ktw.circumvent.model

/** How good one letter of a guess is, worst first, so a key keeps the best mark it ever got. */
enum class LetterMark(val wire: Char, val symbol: String, val spoken: String) {
    ABSENT('a', "⬛", "not in the word"),
    PRESENT('p', "🟨", "in the word, in another place"),
    CORRECT('c', "🟩", "correct"),
    ;

    companion object {
        /** From "cpaaa". Null for anything that isn't the marks of a whole guess. */
        fun row(value: Any?): List<LetterMark>? = (value as? String)
            ?.mapNotNull { letter -> entries.firstOrNull { it.wire == letter } }
            ?.takeIf { it.size == WordGuess.WORD_LENGTH && it.size == value.length }
    }
}

/** A guess the server has judged, in capitals. */
data class JudgedGuess(val word: String, val marks: List<LetterMark>) {
    val letters: List<Pair<Char, LetterMark>> get() = word.toList().zip(marks)

    /** For TalkBack: "A correct, P in the word, in another place". */
    val spoken: String get() = letters.joinToString("; ") { (letter, mark) -> "$letter ${mark.spoken}" }
}

/** The colors of someone's guesses, without the letters. */
typealias GuessPattern = List<List<LetterMark>>

/**
 * The rules and texts of Word Guess that the app needs. The server judges the guesses; see
 * `firebase/functions/src/wordGuess.ts`.
 */
object WordGuess {
    /** `kind` of such a game. */
    const val KIND = "wordGuess"
    const val NAME = "Word Guess"
    const val WORD_LENGTH = 5
    const val MAX_GUESSES = 6

    val KEY_ROWS = listOf("QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM")

    /** The best mark of every letter guessed so far. */
    fun keyMarks(guesses: List<JudgedGuess>): Map<Char, LetterMark> = buildMap {
        for (guess in guesses) {
            guess.letters.forEach { (letter, mark) ->
                if (mark >= (get(letter) ?: mark)) put(letter, mark)
            }
        }
    }

    fun isSolved(pattern: GuessPattern): Boolean =
        pattern.lastOrNull()?.all { it == LetterMark.CORRECT } == true

    /** "3/6", or "X/6" for someone who didn't find the word. */
    fun points(pattern: GuessPattern): String = "${if (isSolved(pattern)) pattern.size else "X"}/$MAX_GUESSES"

    /**
     * Everyone who found the word in the fewest guesses, in the order they finished. Nobody when
     * nobody found it. Keep the same as `wordWinnersOf` in `wordGuess.ts`.
     */
    fun winners(playedIds: List<String>, patterns: Map<String, GuessPattern>): List<String> {
        val solved = playedIds.filter { uid -> patterns[uid]?.let(::isSolved) == true }
        val best = solved.minOfOrNull { patterns.getValue(it).size }
        return solved.filter { patterns.getValue(it).size == best }
    }

    /** What someone can send to others: the colors give nothing of the word away. */
    fun shareText(pattern: GuessPattern): String =
        "$NAME ${points(pattern)}\n\n" + pattern.joinToString("\n") { row -> row.joinToString("") { it.symbol } }
}
