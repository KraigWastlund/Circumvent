package com.ktw.circumvent.data

import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.ktw.circumvent.model.TriviaStatus
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart

class GameRepository(private val db: FirebaseFirestore = FirebaseFirestore.getInstance()) {
    /**
     * Whether Trivia can be played, now and after every change, so it appears without an app
     * update once questions are loaded. For `ComposerMenu.isTriviaReady`.
     */
    fun observeTriviaReady(): Flow<Boolean> = triviaReady(observeTriviaStatus())

    private fun observeTriviaStatus(): Flow<Reading<TriviaStatus?>> = callbackFlow {
        // Metadata changes too, so a missing copy on this phone is followed by the server's answer.
        val registration = db.collection("gameStatus").document("trivia")
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("The game status is unavailable."))
                    return@addSnapshotListener
                }
                val status = snapshot.data?.let(FirestoreMapper::triviaStatus)
                trySend(documentReading(status, snapshot.exists(), snapshot.metadata.isFromCache))
            }
        awaitClose { registration.remove() }
    }
}

/** False until the status is known, and when the server says there is none. */
internal fun triviaReady(status: Flow<Reading<TriviaStatus?>>): Flow<Boolean> =
    status.keepListening().map { it?.isReady == true }.onStart { emit(false) }.distinctUntilChanged()
