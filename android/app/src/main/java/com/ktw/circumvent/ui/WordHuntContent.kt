package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.GemBlitz
import com.ktw.circumvent.model.HuntGrid
import com.ktw.circumvent.model.TodaysGame
import com.ktw.circumvent.model.WordHunt
import com.ktw.circumvent.model.WordHuntResults
import java.util.Locale

/** One person's score in Word Hunt, with the longest word they found. */
data class WordHuntScore(
    override val uid: String,
    override val name: String,
    val score: Int,
    val bestWord: String?,
    override val isWinner: Boolean,
) : PlayerScore {
    override val points: String get() = GemBlitz.number(score)
    override val detail: String? get() = bestWord?.let { "Longest word: ${WordHuntTexts.capitals(it)}" }
    override val spoken: String
        get() = "$name, ${GemBlitzTexts.points(score)}" +
            (bestWord?.let { ", longest word $it" } ?: "") + (if (isWinner) ", winner" else "")
}

object WordHuntTexts {
    fun capitals(word: String): String = word.uppercase(Locale.ROOT)

    fun words(count: Int): String = if (count == 1) "1 word" else "$count words"

    /** "1:05". */
    fun time(seconds: Int): String = String.format(Locale.US, "%d:%02d", seconds / 60, seconds % 60)

    /** What became of the last word. */
    fun attempt(attempt: HuntAttempt): String = when (attempt.verdict) {
        HuntVerdict.FOUND -> worth(attempt.word)
        HuntVerdict.REPEATED -> "${capitals(attempt.word)} — already found"
        HuntVerdict.TOO_SHORT -> "${capitals(attempt.word)} — too short"
        HuntVerdict.NOT_A_WORD -> "${capitals(attempt.word)} — not in the word list"
    }

    /** "TEQUILA  +1,800". */
    fun worth(word: String): String = "${capitals(word)}  +${GemBlitz.number(WordHunt.points(word))}"

    /** Everyone who has played, highest first; the same scores in the order they finished. */
    fun scores(playedIds: List<String>, results: WordHuntResults, name: (String) -> String?): List<WordHuntScore> {
        val winners = GemBlitz.winners(playedIds, results.scores)
        return playedIds.mapNotNull { uid ->
            val score = results.scores[uid] ?: return@mapNotNull null
            WordHuntScore(uid, GameTexts.name(name(uid)), score, results.bestWords[uid], uid in winners)
        }.sortedByDescending { it.score }
    }

    /** "Logan won Word Hunt with 4,200 points", as in the notification; see `huntResultText` in `wordHunt.ts`. */
    fun result(scores: List<WordHuntScore>): String {
        val winners = scores.filter { it.isWinner }
        val points = GemBlitzTexts.points(winners.firstOrNull()?.score ?: return GameTexts.NOBODY_PLAYED)
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won Word Hunt with $points" else "$names tied at Word Hunt with $points"
    }
}

/** What the screen of a game of Word Hunt shows. */
sealed interface WordHuntContent {
    data object Loading : WordHuntContent

    data class Message(val text: String) : WordHuntContent

    data class Ready(
        /** Why this game opened instead of a new one. */
        val notice: String?,
        val played: String,
        val canPlay: Boolean,
        /** "Play" or "Continue". */
        val action: String,
        val isJoining: Boolean,
        val problem: String?,
    ) : WordHuntContent

    data class Board(
        val grid: HuntGrid,
        val words: List<String>,
        val score: Int,
        val secondsLeft: Int,
        val attempt: HuntAttempt?,
        /** For the color of a word while the finger is still on it. */
        val judge: (String) -> HuntVerdict,
    ) : WordHuntContent

    data object Sending : WordHuntContent

    data class SendFailed(val why: String) : WordHuntContent

    data class Results(
        val notice: String?,
        /** "You scored 3,100 points with 4 words"; null when this person wasn't done. */
        val own: String?,
        /** Who won, or how many have played so far. */
        val status: String,
        val scores: List<WordHuntScore>,
        /** This person's own, longest first. */
        val words: List<String>,
    ) : WordHuntContent

    companion object {
        fun of(session: WordHuntSession, followed: FollowedGame, uid: String, name: (String) -> String?): WordHuntContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            return when (session.phase) {
                WordHuntSession.Phase.HUNTING -> session.grid?.let { grid ->
                    Board(grid, session.words, WordHunt.score(session.words), session.secondsLeft, session.attempt, session::judge)
                } ?: Loading
                WordHuntSession.Phase.SENDING -> session.problem?.let { SendFailed(it) } ?: Sending
                WordHuntSession.Phase.RESULTS -> results(session, followed, name)
                WordHuntSession.Phase.READY, WordHuntSession.Phase.JOINING -> {
                    val game = followed.game
                    val isJoining = session.phase == WordHuntSession.Phase.JOINING
                    when {
                        game == null -> if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                        followed.canReadResults(uid) -> results(session, followed, name)
                        // Getting back to a game needs no Play.
                        followed.isPlaying(uid) && isJoining -> Loading
                        else -> Ready(
                            notice = session.today?.message(WordHunt.NAME),
                            played = GameTexts.played(game.playedIds.size),
                            canPlay = game.hasPlace(uid),
                            action = if (followed.isPlaying(uid)) GameCardState.CONTINUE else GameCardState.PLAY,
                            isJoining = isJoining,
                            problem = session.problem,
                        )
                    }
                }
            }
        }

        /** From this person's own result, the stored results, or both. The stored ones have the newest scores. */
        private fun results(session: WordHuntSession, followed: FollowedGame, name: (String) -> String?): WordHuntContent {
            val own = session.own
            val stored = followed.results as? WordHuntResults
            if (own == null && stored == null) {
                return if (followed.isUnavailable || followed.areResultsUnavailable) {
                    Message("The results can't be opened right now.")
                } else {
                    Loading
                }
            }
            // Right after sending, the two can each know of someone the other doesn't have yet.
            val all = WordHuntResults(
                scores = own?.results?.scores.orEmpty() + stored?.scores.orEmpty(),
                bestWords = own?.results?.bestWords.orEmpty() + stored?.bestWords.orEmpty(),
            )
            val game = followed.game ?: ChatGame()
            val scores = WordHuntTexts.scores(game.playedIds + (all.scores.keys - game.playedIds.toSet()).sorted(), all, name)
            val isFinished = game.isFinished || own?.isFinished == true
            return Results(
                // Not after playing it just now.
                notice = session.notice ?: session.today?.takeIf { it == TodaysGame.PLAYED }?.message(WordHunt.NAME),
                own = own?.let { "You scored ${GemBlitzTexts.points(it.score)} with ${WordHuntTexts.words(it.words.size)}" },
                status = if (isFinished) {
                    WordHuntTexts.result(scores)
                } else {
                    "${GameTexts.played(scores.size)}. The winner shows here when the game ends."
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
                words = own?.words.orEmpty().sortedByDescending { it.length },
            )
        }
    }
}
