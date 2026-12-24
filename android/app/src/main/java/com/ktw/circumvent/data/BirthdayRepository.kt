package com.ktw.circumvent.data

import com.google.firebase.Timestamp
import com.google.firebase.firestore.CollectionReference
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.ktw.circumvent.model.Birthday
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await
import java.time.Instant
import java.util.Date

/**
 * This person's own birthday, in `users/{uid}/events`. The onProfileEventWritten Cloud Function
 * copies it to the chats in `sharedWith`, and sendEventReminders sends the reminder due at
 * `remindAt`.
 */
class BirthdayRepository(private val db: FirebaseFirestore = FirebaseFirestore.getInstance()) {
    private fun events(uid: String): CollectionReference =
        db.collection("users").document(uid).collection("events")

    /** Normally one or none. */
    fun observe(uid: String): Flow<Reading<List<Birthday>>> = callbackFlow {
        val readings = LocalListReadings<Birthday>()
        // Metadata changes too, so an empty offline result is followed by the server's.
        val registration = events(uid).addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("Your birthday is unavailable."))
                return@addSnapshotListener
            }
            val birthdays = snapshot.documents.mapNotNull { document -> document.data?.let { Birthday.from(document.id, it) } }
            trySend(readings.next(birthdays, snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }

    suspend fun save(birthday: Birthday, uid: String, name: String) {
        val fields = birthday.fields(name) + mapOf(
            "remindAt" to Timestamp(Date.from(birthday.nextReminder(Instant.now()))),
            "updatedAt" to FieldValue.serverTimestamp(),
        )
        if (birthday.id != null) {
            events(uid).document(birthday.id).update(fields).await()
        } else {
            events(uid).document()
                .set(fields + mapOf("createdBy" to uid, "createdAt" to FieldValue.serverTimestamp()))
                .await()
        }
    }

    suspend fun delete(id: String, uid: String) {
        events(uid).document(id).delete().await()
    }

    /** Keeps the birthday under the person's current name. */
    suspend fun rename(uid: String, name: String) {
        val title = Birthday.title(name)
        events(uid).get().await().documents
            .filter { document -> document.data?.let { Birthday.from(document.id, it) } != null }
            .filter { it.getString("title") != title }
            .forEach { it.reference.update("title", title, "updatedAt", FieldValue.serverTimestamp()).await() }
    }
}
