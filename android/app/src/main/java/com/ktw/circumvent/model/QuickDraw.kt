package com.ktw.circumvent.model

/**
 * Quick Draw: one person draws a secret word, and everyone else in the chat watches and guesses,
 * live. The server keeps the word, the time and the points; see `quickDraw.ts` for the rules.
 */
object QuickDraw {
    const val KIND = "quickDraw"
    const val NAME = "Doodle Guess"

    /** How long a drawing takes. The same as `DRAW_MS` in `quickDraw.ts`. */
    const val DRAW_SECONDS = 45

    /** Coordinates go from 0 to this across the square canvas, on every phone. */
    const val CANVAS_SIZE = 1000

    /** The longest guess the server takes. */
    const val MAX_GUESS_LENGTH = 40

    /** Two numbers for each point; the rules take 200. */
    const val MAX_PART_NUMBERS = 200

    /** A guess as the server keeps it, so what was typed can be compared with it. */
    fun tidy(guess: String): String = guess.trim().replace(Regex("\\s+"), " ")

    /** Everyone with the most points; nobody when all have none. The same as `drawWinnersOf` in `quickDraw.ts`. */
    fun winners(playedIds: List<String>, scores: Map<String, Int>): List<String> {
        val best = playedIds.maxOfOrNull { scores[it] ?: 0 } ?: 0
        return if (best == 0) emptyList() else playedIds.filter { scores[it] == best }
    }
}

/** The colors to draw with. The canvas is white in dark mode too, so they look the same to everyone. */
enum class DrawColor(val wire: String, val argb: Long, val label: String) {
    BLACK("black", 0xFF1C1C1E, "Black"),
    RED("red", 0xFFE53935, "Red"),
    ORANGE("orange", 0xFFFB8C00, "Orange"),
    YELLOW("yellow", 0xFFFDD835, "Yellow"),
    GREEN("green", 0xFF43A047, "Green"),
    BLUE("blue", 0xFF1E88E5, "Blue"),
    PURPLE("purple", 0xFF8E24AA, "Purple"),
    BROWN("brown", 0xFF795548, "Brown"),
}

/** `live` in the game's document: what the whole chat may know about how it stands. */
data class DrawLive(
    val phase: Phase,
    /** 1 for the first; 0 before it. */
    val round: Int,
    val rounds: Int,
    val scores: Map<String, Int> = emptyMap(),
    /** Null while waiting. */
    val drawerId: String? = null,
    /** When this phase is over, in milliseconds by the server's clock. */
    val endsAt: Long = 0,
    /** How many letters each word has. */
    val lengths: List<Int> = emptyList(),
    /** Only in the reveal, as are the next two. */
    val word: String? = null,
    /** Null when nobody guessed it. */
    val winnerId: String? = null,
    /** What the round brought. */
    val points: Map<String, Int> = emptyMap(),
    /** Who is waiting for the first round. Null after that, and until someone has joined. */
    val lobby: DrawLobby? = null,
) {
    /** [WAITING] in the lobby, and later for a second person. [REVEAL] shows the word before the next round. */
    enum class Phase(val wire: String) { WAITING("waiting"), DRAWING("drawing"), REVEAL("reveal") }

    /** Before the first round. */
    val isLobby: Boolean get() = phase == Phase.WAITING && round == 0

    fun isDrawnBy(uid: String): Boolean = phase == Phase.DRAWING && drawerId == uid
}

/** Everyone who has the game open before it begins. */
data class DrawLobby(
    /** Who starts it. Null when that person's app is too old for it; then it begins with the second person. */
    val host: String?,
    /** In the order they came. */
    val here: List<String>,
)

/** A piece of a line, which is how the others get to see it grow. */
data class StrokePart(
    val round: Int,
    /** A later line has a higher number. */
    val stroke: Int,
    /** From 0. Each part begins where the last one ended. */
    val part: Int,
    val color: DrawColor,
    /** x and y in turn. A single point is a dot. */
    val points: List<Int>,
) {
    /** Of its document. */
    val id: String get() = "${round}_${stroke}_$part"
}

/** Someone's guess that wasn't right. */
data class WrongGuess(val id: String, val uid: String, val text: String, /** Milliseconds; null until the server's time is known. */ val at: Long?)

/** What someone is typing in the guess box. Only the person who draws gets to see it. */
data class GuessDraft(val uid: String, val text: String)

/** What the server says to joining, guessing and going on. */
data class DrawReply(
    /** The server's clock in milliseconds. */
    val now: Long,
    val round: Int,
    /** Only for the person who draws. */
    val word: String? = null,
    /** Null when the round was over already. */
    val isCorrect: Boolean? = null,
)
