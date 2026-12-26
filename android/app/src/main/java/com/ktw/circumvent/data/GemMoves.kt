package com.ktw.circumvent.data

import com.google.firebase.FirebaseApp
import com.ktw.circumvent.model.GemMove

/**
 * The moves of games of Gem Blitz that aren't finished. The server only gets them all at the end,
 * so they stay on this phone until then: a game goes on where it was left. Used on the main thread.
 */
class GemMoves(private val storage: DraftStorage) {
    /** Drops the games of whoever signed out. */
    fun keepOnly(uid: String?) =
        storage.keys().filter { uid == null || !it.startsWith("$uid/") }.forEach { storage.set(it, null) }

    fun load(uid: String, gameId: String): List<GemMove> = storage.get("$uid/$gameId").orEmpty()
        .split(",").mapNotNull { code -> code.toIntOrNull()?.let(GemMove::of) }

    /** No moves removes the game. */
    fun save(uid: String, gameId: String, moves: List<GemMove>) =
        storage.set("$uid/$gameId", moves.joinToString(",") { it.code.toString() }.ifEmpty { null })

    companion object {
        val shared by lazy { GemMoves(PreferencesDraftStorage(FirebaseApp.getInstance().applicationContext, "gemMoves")) }
    }
}
