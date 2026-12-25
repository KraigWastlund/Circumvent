package com.ktw.circumvent.model

/**
 * `gameStatus/trivia`: how many questions of each difficulty are loaded, and nothing about the
 * questions themselves. Written by `publish-trivia.mjs`.
 */
data class TriviaStatus(val easy: Int, val medium: Int, val hard: Int) {
    /** A game of any level can start. The same on iPhone (`TriviaStatus` in `ChatGame.swift`). */
    val isReady: Boolean get() = minOf(easy, medium, hard) >= QUESTIONS_PER_GAME

    companion object {
        const val QUESTIONS_PER_GAME = 10
    }
}
