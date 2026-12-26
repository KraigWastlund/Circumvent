package com.ktw.circumvent.data

import com.google.firebase.firestore.DocumentReference
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.SetOptions
import com.ktw.circumvent.model.PinnedChats
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

/** This person's pinned chats, in `users/{uid}/settings/chatList`. Shared with iPhone. */
class PinnedChatsRepository(private val db: FirebaseFirestore = FirebaseFirestore.getInstance()) {
    private fun document(uid: String): DocumentReference =
        db.collection("users").document(uid).collection("settings").document("chatList")

    /** Starts with Firestore's copy on the phone, so the grid is there right away. */
    fun observe(uid: String): Flow<Reading<PinnedChats>> = callbackFlow {
        val registration = document(uid).addSnapshotListener { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("Pinned chats are unavailable."))
                return@addSnapshotListener
            }
            trySend(Reading.Value(FirestoreMapper.pinnedChats(snapshot.data.orEmpty()), snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }

    /** Pins at the end. Changes only this chat, so pins made on another device at the same time stay. */
    suspend fun pin(uid: String, chatId: String) = write(uid, CHAT_IDS, FieldValue.arrayUnion(chatId))

    suspend fun unpin(uid: String, chatId: String) = write(uid, CHAT_IDS, FieldValue.arrayRemove(chatId))

    suspend fun setOrder(uid: String, chatIds: List<String>) = write(uid, CHAT_IDS, chatIds)

    suspend fun setColumns(uid: String, columns: Int) = write(uid, COLUMNS, columns)

    private suspend fun write(uid: String, field: String, value: Any) {
        document(uid).set(mapOf(field to value), SetOptions.merge()).await()
    }

    companion object {
        const val CHAT_IDS = "pinnedChatIds"
        const val COLUMNS = "pinnedColumns"
    }
}
