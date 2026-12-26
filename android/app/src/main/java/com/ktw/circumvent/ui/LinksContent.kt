package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.Links
import com.ktw.circumvent.model.LinksGroup
import com.ktw.circumvent.model.LinksPattern
import com.ktw.circumvent.model.LinksResults
import com.ktw.circumvent.model.TodaysGame
import java.util.Locale

/** One person's score in Links. */
data class LinksScore(
    override val uid: String,
    override val name: String,
    val pattern: LinksPattern,
    val seconds: Int,
    override val isWinner: Boolean,
) : PlayerScore {
    /** "4/4": the groups they found. */
    override val points: String get() = Links.points(pattern)

    /** "1 mistake, 2:05": what decides between people with as many groups. */
    override val detail: String get() = LinksTexts.detail(pattern, seconds)

    override val spoken: String
        get() = "$name found ${Links.found(pattern)} of ${Links.GROUP_COUNT} groups with " +
            "${LinksTexts.mistakes(Links.mistakes(pattern))} in ${LinksTexts.spokenTime(seconds)}" + if (isWinner) ", winner" else ""
}

object LinksTexts {
    const val NOBODY_FOUND_ONE = "Nobody found a group in Four of a Kind"

    fun mistakes(count: Int): String = when (count) {
        0 -> "no mistakes"
        1 -> "1 mistake"
        else -> "$count mistakes"
    }

    /** "2:05", or "1:02:05" for someone who took a break. */
    fun time(seconds: Int): String {
        val (hours, minutes) = seconds / 3600 to seconds / 60 % 60
        return if (hours > 0) {
            String.format(Locale.US, "%d:%02d:%02d", hours, minutes, seconds % 60)
        } else {
            String.format(Locale.US, "%d:%02d", minutes, seconds % 60)
        }
    }

    fun spokenTime(seconds: Int): String = listOf(seconds / 3600 to "hour", seconds / 60 % 60 to "minute", seconds % 60 to "second")
        .filter { (count) -> count > 0 }
        .joinToString(" ") { (count, unit) -> if (count == 1) "1 $unit" else "$count ${unit}s" }
        .ifEmpty { "0 seconds" }

    fun detail(pattern: LinksPattern, seconds: Int): String =
        "${mistakes(Links.mistakes(pattern))}, ${time(seconds)}".replaceFirstChar { it.uppercaseChar() }

    /** Everyone who is done, best first. */
    fun scores(playedIds: List<String>, results: LinksResults, name: (String) -> String?): List<LinksScore> {
        val winners = Links.winners(playedIds, results)
        return playedIds.filter { it in results.patterns }.sortedWith(Links.ranking(results)).map { uid ->
            LinksScore(uid, GameTexts.name(name(uid)), results.patterns.getValue(uid), results.seconds[uid] ?: 0, uid in winners)
        }
    }

    /** "Ann won Four of a Kind with all 4 groups", as in the notification; see `linksResultText` in `links.ts`. */
    fun result(scores: List<LinksScore>): String {
        val winners = scores.filter { it.isWinner }
        val found = Links.found(winners.firstOrNull()?.pattern ?: return NOBODY_FOUND_ONE)
        val groups = if (found == Links.GROUP_COUNT) "all $found groups" else "$found of ${Links.GROUP_COUNT} groups"
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won Four of a Kind with $groups" else "$names tied at Four of a Kind with $groups"
    }
}

/** What the screen of a game of Links shows. */
sealed interface LinksContent {
    data object Loading : LinksContent

    data class Message(val text: String) : LinksContent

    data class Ready(
        /** Why this game opened instead of a new one. */
        val notice: String?,
        val played: String,
        val canPlay: Boolean,
        /** "Play" or "Continue". */
        val action: String,
        val isJoining: Boolean,
        val problem: String?,
    ) : LinksContent

    data class Board(
        val found: List<LinksGroup>,
        /** Those that are still to be sorted. */
        val words: List<String>,
        val selected: List<String>,
        val mistakesLeft: Int,
        val seconds: Int,
        val message: String?,
        val misses: Int,
        val isSending: Boolean,
        val canSelect: Boolean,
        val canSubmit: Boolean,
    ) : LinksContent

    data class Results(
        val notice: String?,
        /** "You found all 4 groups"; null when this person wasn't done. */
        val own: String?,
        /** "1 mistake, 2:05". */
        val ownDetail: String?,
        /** For sharing. */
        val ownPattern: LinksPattern?,
        val groups: List<LinksGroup>,
        /** Who won, or how many have played so far. */
        val status: String,
        val scores: List<LinksScore>,
    ) : LinksContent

    companion object {
        fun of(session: LinksSession, followed: FollowedGame, uid: String, name: (String) -> String?): LinksContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            return when (session.phase) {
                LinksSession.Phase.PLAYING, LinksSession.Phase.REVEALING -> Board(
                    found = session.found,
                    words = session.words,
                    selected = session.selected,
                    mistakesLeft = session.mistakesLeft,
                    seconds = session.seconds,
                    message = session.message,
                    misses = session.misses,
                    isSending = session.isSending,
                    canSelect = session.canSelect,
                    canSubmit = session.canSubmit,
                )
                LinksSession.Phase.RESULTS -> results(session, followed, uid, name)
                LinksSession.Phase.READY, LinksSession.Phase.JOINING -> {
                    val game = followed.game
                    val isJoining = session.phase == LinksSession.Phase.JOINING
                    when {
                        game == null -> if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                        followed.canReadResults(uid) -> results(session, followed, uid, name)
                        // Getting back to a game needs no Play.
                        followed.isPlaying(uid) && isJoining -> Loading
                        else -> Ready(
                            notice = session.today?.message(Links.NAME),
                            played = GameTexts.played(game.playedIds.size),
                            canPlay = game.hasPlace(uid),
                            action = if (followed.isPlaying(uid)) GameCardState.CONTINUE else GameCardState.PLAY,
                            isJoining = isJoining,
                            problem = session.message,
                        )
                    }
                }
            }
        }

        /** From this person's own result, the stored results, or both. The stored ones have the newest scores. */
        private fun results(session: LinksSession, followed: FollowedGame, uid: String, name: (String) -> String?): LinksContent {
            val done = session.done
            val stored = followed.results as? LinksResults
            val groups = (stored ?: done?.results)?.groups
                ?: return if (followed.isUnavailable || followed.areResultsUnavailable) {
                    Message("The results can't be opened right now.")
                } else {
                    Loading
                }
            // Right after the last try, the two can each know of someone the other doesn't have yet.
            val all = LinksResults(
                groups = groups,
                patterns = done?.results?.patterns.orEmpty() + stored?.patterns.orEmpty(),
                seconds = done?.results?.seconds.orEmpty() + stored?.seconds.orEmpty(),
            )
            val game = followed.game ?: ChatGame()
            val scores = LinksTexts.scores(game.playedIds + (all.patterns.keys - game.playedIds.toSet()).sorted(), all, name)
            val isFinished = game.isFinished || done?.isFinished == true
            val own = scores.firstOrNull { it.uid == uid }
            return Results(
                // Not after playing it just now.
                notice = session.notice ?: session.today?.takeIf { it == TodaysGame.PLAYED }?.message(Links.NAME),
                own = own?.let {
                    when (val found = Links.found(it.pattern)) {
                        Links.GROUP_COUNT -> "You found all $found groups"
                        0 -> "You didn't find a group"
                        else -> "You found $found of ${Links.GROUP_COUNT} groups"
                    }
                },
                ownDetail = own?.detail,
                ownPattern = own?.pattern,
                groups = all.groups,
                status = when {
                    !isFinished -> "${GameTexts.played(scores.size)}. The winner shows here when the game ends."
                    scores.isEmpty() -> GameTexts.NOBODY_PLAYED
                    else -> LinksTexts.result(scores)
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
            )
        }
    }
}
