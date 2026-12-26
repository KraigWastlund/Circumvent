package com.ktw.circumvent.data

import com.google.firebase.FirebaseApp
import com.ktw.circumvent.model.Slide

/**
 * The moves of games of 2048 Sprint that aren't sent yet. The server only gets them when the game is
 * over, so they stay on this phone until then. Used on the main thread.
 */
class SprintMoves(private val storage: DraftStorage) {
    /** Drops the games of whoever signed out. */
    fun keepOnly(uid: String?) =
        storage.keys().filter { uid == null || !it.startsWith("$uid/") }.forEach { storage.set(it, null) }

    /** One digit for each move. */
    fun load(uid: String, gameId: String): List<Slide> =
        storage.get("$uid/$gameId").orEmpty().mapNotNull { Slide.entries.getOrNull(it.digitToIntOrNull() ?: -1) }

    /** No moves removes the game. */
    fun save(uid: String, gameId: String, moves: List<Slide>) =
        storage.set("$uid/$gameId", moves.joinToString("") { it.ordinal.toString() }.ifEmpty { null })

    companion object {
        val shared by lazy { SprintMoves(PreferencesDraftStorage(FirebaseApp.getInstance().applicationContext, "sprintMoves")) }
    }
}
