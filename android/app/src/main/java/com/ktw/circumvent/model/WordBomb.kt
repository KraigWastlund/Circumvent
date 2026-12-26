package com.ktw.circumvent.model

/**
 * The rules of Word Bomb: a bomb goes around, and whoever has it needs a word with the given
 * letters before the fuse burns down. The server plays it (`wordBomb.ts`); the app shows how it
 * stands and says what its person does.
 */
object WordBomb {
    /** `kind` of such a game. */
    const val KIND = "wordBomb"
    const val NAME = "Word Fuse"
    const val LIVES = 3
    const val MIN_PLAYERS = 2

    /** How long after a fuse the bomb goes off, so a word that is on its way still counts. */
    const val GRACE_MS = 1_000L

    /** The bomb trembles and ticks higher with less of the fuse left than this. */
    const val HURRY_SHARE = 0.35f
}

/** The last thing that happened to the bomb. */
sealed interface BombEvent {
    val uid: String

    data class Found(override val uid: String, val word: String) : BombEvent

    data class Boom(override val uid: String, val combo: String) : BombEvent
}

/** Whose turn it is. Times are in milliseconds on the server's clock. */
data class BombTurn(
    val uid: String,
    /** In lowercase. */
    val combo: String,
    val startsAt: Long,
    val endsAt: Long,
)

/** `bomb` in the document of a game of Word Bomb. */
data class BombState(
    /** 0 before the first round. */
    val round: Int = 0,
    /** Who has the game open and is in the next round. */
    val circle: List<String> = emptyList(),
    /** Everyone in this round, or in the last one, in the order the bomb goes around. */
    val players: List<String> = emptyList(),
    /** 0 is out. */
    val lives: Map<String, Int> = emptyMap(),
    /** Goes up with everything that happens to the bomb. */
    val turn: Int = 0,
    /** Null before the first round and between rounds. */
    val now: BombTurn? = null,
    val usedWords: List<String> = emptyList(),
    val last: BombEvent? = null,
    /** Of the last round. */
    val winner: String? = null,
    /** How many rounds everyone has won. */
    val wins: Map<String, Int> = emptyMap(),
    /** Who starts the first round. Null after that, and when anyone may. */
    val host: String? = null,
) {
    fun isAlive(uid: String): Boolean = (lives[uid] ?: 0) > 0

    /** What this phone can tell about a word without the server, which has the dictionary. */
    fun problemWith(word: String): BombProblem? = when {
        now == null -> BombProblem.TOO_LATE
        now.combo !in word -> BombProblem.MISSES_COMBO
        word in usedWords -> BombProblem.USED_WORD
        else -> null
    }
}

/** Why a word wasn't taken. */
enum class BombProblem(val wire: String) {
    MISSES_COMBO("missesCombo"),
    USED_WORD("usedWord"),
    NOT_A_WORD("notAWord"),
    TOO_LATE("tooLate"),
}

/** What the app tells `playWordBomb`. */
sealed interface BombAction {
    val wire: String

    /** Has the game open, so is in from the next round on. Said again while waiting for the host. */
    data object Join : BombAction {
        override val wire = "join"
    }

    data object Leave : BombAction {
        override val wire = "leave"
    }

    data object Start : BombAction {
        override val wire = "start"
    }

    data class Word(val turn: Int, val word: String) : BombAction {
        override val wire = "word"
    }

    /** The fuse of this turn has burned down. */
    data class Boom(val turn: Int) : BombAction {
        override val wire = "boom"
    }
}

/** @param now The server's clock, in milliseconds. */
data class BombReply(val now: Long, val problem: BombProblem? = null)

/**
 * The server's clock, which fuses go by, so they are right on a phone whose own clock is off.
 *
 * @param clock Milliseconds that go on evenly.
 * @param guess What the phone thinks the time is, until the server has said something.
 */
class ServerClock(private val clock: () -> Long, guess: Long) {
    private var ahead = guess - clock()
    private var delay = Long.MAX_VALUE

    fun now(): Long = clock() + ahead

    /** The server's time came with a reply. The faster the reply, the better it tells the time. */
    fun learn(serverNow: Long, askedAt: Long) {
        val took = clock() - askedAt
        if (took > delay) return
        delay = took
        ahead = serverNow + took / 2 - clock()
    }
}
