package com.ktw.circumvent.data

import android.content.Context
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.model.HuntGrid
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The words found in games of Word Hunt that aren't sent yet. The server only gets them when the
 * time is up, so they stay on this phone until then. Used on the main thread.
 */
class HuntWords(private val storage: DraftStorage) {
    /** Drops the games of whoever signed out. */
    fun keepOnly(uid: String?) =
        storage.keys().filter { uid == null || !it.startsWith("$uid/") }.forEach { storage.set(it, null) }

    fun load(uid: String, gameId: String): List<String> =
        storage.get("$uid/$gameId").orEmpty().split(",").filter { it.isNotEmpty() }

    /** No words removes the game. */
    fun save(uid: String, gameId: String, words: List<String>) =
        storage.set("$uid/$gameId", words.joinToString(",").ifEmpty { null })

    companion object {
        val shared by lazy { HuntWords(PreferencesDraftStorage(FirebaseApp.getInstance().applicationContext, "huntWords")) }
    }
}

/** Tells which words are in a grid. */
fun interface HuntDictionary {
    suspend fun wordsIn(grid: HuntGrid): Set<String>

    companion object {
        /** `firebase/functions/words/wordHunt.txt`, the server's own list; build.gradle.kts puts it in the app. */
        private const val FILE = "wordHunt.txt"

        /** Reads the list once for each game rather than keeping all of it in memory. */
        fun of(context: Context) = HuntDictionary { grid ->
            withContext(Dispatchers.IO) { context.assets.open(FILE).bufferedReader().useLines(grid::wordsIn) }
        }

        val shared by lazy { of(FirebaseApp.getInstance().applicationContext) }
    }
}
