package com.ktw.circumvent.data

import com.google.firebase.firestore.CollectionReference
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.ktw.circumvent.model.Bookmark
import com.ktw.circumvent.model.Message
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

/** This person's bookmarks, in `users/{uid}/bookmarks`. They only point at the messages. */
class BookmarkRepository(private val db: FirebaseFirestore = FirebaseFirestore.getInstance()) {
    private fun bookmarks(uid: String): CollectionReference =
        db.collection("users").document(uid).collection("bookmarks")

    /** Newest first. */
    fun observe(uid: String): Flow<Reading<List<Bookmark>>> = callbackFlow {
        val readings = LocalListReadings<Bookmark>()
        // Metadata changes too, so an empty offline result is followed by the server's.
        val registration = bookmarks(uid).addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("Bookmarks are unavailable."))
                return@addSnapshotListener
            }
            val list = snapshot.documents
                .mapNotNull { document -> document.estimatedData?.let { FirestoreMapper.bookmark(document.id, it) } }
                .sortedByDescending { it.createdAtEpochMs }
            trySend(readings.next(list, snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }

    suspend fun add(uid: String, message: Message) {
        bookmarks(uid).document(message.id)
            .set(mapOf("chatId" to message.chatId, "createdAt" to FieldValue.serverTimestamp()))
            .await()
    }

    suspend fun remove(uid: String, messageId: String) {
        bookmarks(uid).document(messageId).delete().await()
    }
}
