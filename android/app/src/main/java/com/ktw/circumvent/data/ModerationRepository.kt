package com.ktw.circumvent.data

import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.functions.FirebaseFunctions
import com.ktw.circumvent.util.ModerationLogic
import com.ktw.circumvent.util.ReportReason
import com.ktw.circumvent.util.ReportTarget
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

/**
 * Blocking and reporting. Both are written by Cloud Functions; the app can only read the list of
 * people it blocked.
 */
class ModerationRepository(
    private val db: FirebaseFirestore = FirebaseFirestore.getInstance(),
    private val functions: FirebaseFunctions = FirebaseFunctions.getInstance(),
) {
    /** The people [uid] blocked, oldest first. Null when they never blocked anyone. */
    fun observeBlockedUids(uid: String): Flow<Reading<List<String>?>> = callbackFlow {
        val registration = db.collection("blocks").document(uid)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("Blocked people are unavailable."))
                    return@addSnapshotListener
                }
                val uids = snapshot.data?.let(FirestoreMapper::blockedUids)
                trySend(documentReading(uids, exists = uids != null, fromCache = snapshot.metadata.isFromCache))
            }
        awaitClose { registration.remove() }
    }

    suspend fun setBlocked(uid: String, blocked: Boolean) {
        functions.getHttpsCallable("setUserBlocked")
            .call(mapOf("uid" to uid, "blocked" to blocked))
            .await()
    }

    suspend fun report(target: ReportTarget, reason: ReportReason, note: String) {
        functions.getHttpsCallable("reportUser").call(reportRequest(target, reason, note)).await()
    }

    companion object {
        /** What `reportUser` expects. */
        fun reportRequest(target: ReportTarget, reason: ReportReason, note: String): Map<String, Any?> = mapOf(
            "chatId" to target.chatId,
            "uid" to target.uid,
            "messageId" to target.messageId,
            "reason" to reason.wireValue,
            "note" to ModerationLogic.note(note),
        )
    }
}
