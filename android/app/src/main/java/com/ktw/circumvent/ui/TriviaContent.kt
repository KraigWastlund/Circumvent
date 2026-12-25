package com.ktw.circumvent.ui

import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.FollowedGame
import com.ktw.circumvent.model.Trivia
import com.ktw.circumvent.model.TriviaQuestion
import com.ktw.circumvent.model.TriviaResults

/** One person's score in Trivia. */
data class TriviaScore(
    override val uid: String,
    override val name: String,
    /** Right answers. */
    val score: Int,
    override val isWinner: Boolean,
) : PlayerScore {
    override val points: String get() = score.toString()
    override val spoken: String get() = "$name, ${Trivia.points(score)}" + if (isWinner) ", winner" else ""
}

object TriviaTexts {
    /** Everyone who has played, highest first; the same scores in the order they played. */
    fun scores(playedIds: List<String>, scores: Map<String, Int>, name: (String) -> String?): List<TriviaScore> {
        val winners = Trivia.winners(playedIds, scores)
        return playedIds
            .mapNotNull { uid -> scores[uid]?.let { TriviaScore(uid, GameTexts.name(name(uid)), it, uid in winners) } }
            .sortedByDescending { it.score }
    }

    /** "Logan won Trivia with 8 out of 10", as in the notification; see `resultText` in `games.ts`. */
    fun result(scores: List<TriviaScore>): String {
        val winners = scores.filter { it.isWinner }
        val points = Trivia.points(winners.firstOrNull()?.score ?: return GameTexts.NOBODY_PLAYED)
        val names = GameTexts.together(winners.map { it.name })
        return if (winners.size == 1) "$names won Trivia with $points" else "$names tied at Trivia with $points"
    }
}

/** What the screen of a game of Trivia shows. */
sealed interface TriviaContent {
    data object Loading : TriviaContent

    data class Message(val text: String) : TriviaContent

    data class Ready(
        val played: String,
        val canPlay: Boolean,
        val isJoining: Boolean,
        val problem: String?,
    ) : TriviaContent

    data class Question(
        /** Counted from 1. */
        val number: Int,
        val total: Int,
        val question: TriviaQuestion,
        val choice: Int?,
    ) : TriviaContent

    data object Sending : TriviaContent

    data class SendFailed(val why: String) : TriviaContent

    data class Results(
        val notice: String?,
        /** "You got 8 out of 10"; null when this person didn't play. */
        val own: String?,
        /** Who won, or how many have played so far. */
        val status: String,
        val scores: List<TriviaScore>,
        val answers: List<Answer>,
    ) : TriviaContent

    data class Answer(
        val question: String,
        val rightChoice: String,
        /** Null when this person didn't play. */
        val isRight: Boolean?,
        /** Only when it was wrong. */
        val ownChoice: String?,
    )

    companion object {
        fun of(session: TriviaSession, followed: FollowedGame, uid: String, name: (String) -> String?): TriviaContent {
            if (session.isDeleted) return Message(Reason.DELETED.text)
            return when (session.phase) {
                TriviaSession.Phase.ANSWERING -> Question(
                    session.picks.size + 1, session.questions.size, session.questions[session.picks.size], session.choice,
                )
                TriviaSession.Phase.SENDING -> session.problem?.let { SendFailed(it) } ?: Sending
                TriviaSession.Phase.RESULTS -> results(session, followed, name)
                TriviaSession.Phase.READY, TriviaSession.Phase.JOINING -> {
                    val game = followed.game
                    when {
                        game == null -> if (followed.isUnavailable) Message("This game can't be opened right now.") else Loading
                        followed.canReadResults(uid) -> results(session, followed, name)
                        else -> Ready(
                            played = GameTexts.played(game.playedIds.size),
                            canPlay = game.hasPlace(uid),
                            isJoining = session.phase == TriviaSession.Phase.JOINING,
                            problem = session.problem,
                        )
                    }
                }
            }
        }

        /**
         * From this person's own result, the stored results, or both. The stored ones have the
         * newest scores, and only the own result has the person's picks.
         */
        private fun results(session: TriviaSession, followed: FollowedGame, name: (String) -> String?): TriviaContent {
            val own = session.own
            val stored = followed.results as? TriviaResults
            val questions = (own?.results ?: stored)?.questions
                ?: return if (followed.isUnavailable || followed.areResultsUnavailable) {
                    Message("The results can't be opened right now.")
                } else {
                    Loading
                }
            // Right after sending, the two can each know of someone the other doesn't have yet.
            val points = own?.results?.scores.orEmpty() + stored?.scores.orEmpty()
            val game = followed.game ?: ChatGame()
            val scores = TriviaTexts.scores(game.playedIds + (points.keys - game.playedIds.toSet()).sorted(), points, name)
            val isFinished = game.isFinished || own?.isFinished == true
            return Results(
                notice = session.notice,
                own = own?.let { "You got ${Trivia.points(it.score)}" },
                status = if (isFinished) {
                    TriviaTexts.result(scores)
                } else {
                    "${GameTexts.played(scores.size)}. The winner shows here when the game ends."
                },
                // Nobody has won yet while others can still play.
                scores = if (isFinished) scores else scores.map { it.copy(isWinner = false) },
                answers = questions.mapIndexed { index, question ->
                    val pick = own?.picks?.getOrNull(index)
                    val isRight = pick?.let { it == question.answer }
                    Answer(
                        question = question.text,
                        rightChoice = question.choices[question.answer],
                        isRight = isRight,
                        ownChoice = pick?.takeIf { isRight == false }?.let(question.choices::getOrNull),
                    )
                },
            )
        }
    }
}
