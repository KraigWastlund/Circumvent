package com.ktw.circumvent.data

import com.google.firebase.firestore.CollectionReference
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Source
import com.ktw.circumvent.model.SharedList
import com.ktw.circumvent.model.SharedListItem
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

/**
 * A chat's shared lists. Any member can change all of them. Except for deleting a list, changes
 * show right away and are sent later when the phone is offline, so callers must not wait for them
 * before letting the person go on.
 */
class SharedListRepository(private val db: FirebaseFirestore = FirebaseFirestore.getInstance()) {
    private fun lists(chatId: String): CollectionReference =
        db.collection("chats").document(chatId).collection("lists")

    private fun items(chatId: String, listId: String): CollectionReference =
        lists(chatId).document(listId).collection("items")

    fun observeLists(chatId: String): Flow<Reading<List<SharedList>>> =
        observe(lists(chatId), FirestoreMapper::sharedList, SharedList::newestFirst)

    fun observeItems(chatId: String, listId: String): Flow<Reading<List<SharedListItem>>> =
        observe(items(chatId, listId), FirestoreMapper::sharedListItem, SharedListItem::displayOrder)

    private fun <T> observe(
        collection: CollectionReference,
        map: (String, Map<String, *>) -> T?,
        sort: (List<T>) -> List<T>,
    ): Flow<Reading<List<T>>> = callbackFlow {
        val readings = LocalListReadings<T>()
        // Metadata changes too, so an empty offline result is followed by the server's.
        val registration = collection.addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("Lists are unavailable."))
                return@addSnapshotListener
            }
            val elements = snapshot.documents.mapNotNull { document -> document.estimatedData?.let { map(document.id, it) } }
            trySend(readings.next(sort(elements), snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }

    /** False once the server says the list is gone. */
    fun observeExists(chatId: String, listId: String): Flow<Reading<Boolean>> = callbackFlow {
        val registration = lists(chatId).document(listId)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot: DocumentSnapshot?, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("The list is unavailable."))
                    return@addSnapshotListener
                }
                val fromCache = snapshot.metadata.isFromCache
                trySend(
                    if (!snapshot.exists() && fromCache) Reading.Unresolved else Reading.Value(snapshot.exists(), fromCache),
                )
            }
        awaitClose { registration.remove() }
    }

    suspend fun createList(chatId: String, title: String, uid: String) {
        lists(chatId).document().set(
            mapOf("title" to title, "createdBy" to uid, "createdAt" to FieldValue.serverTimestamp()),
        ).await()
    }

    /**
     * Deletes a list and its items. Needs a connection: the items come from the server, so none
     * that another member added are left behind. The list goes last, so if this fails partway it
     * can be tried again.
     */
    suspend fun deleteList(chatId: String, listId: String) {
        val refs = items(chatId, listId).get(Source.SERVER).await().documents.map { it.reference } +
            lists(chatId).document(listId)
        // A batch holds up to 500 writes.
        refs.chunked(400).forEach { chunk ->
            val batch = db.batch()
            chunk.forEach { batch.delete(it) }
            batch.commit().await()
        }
    }

    suspend fun addItem(chatId: String, listId: String, text: String, uid: String) {
        items(chatId, listId).document().set(
            mapOf(
                "text" to text,
                "addedBy" to uid,
                "createdAt" to FieldValue.serverTimestamp(),
                "done" to false,
            ),
        ).await()
    }

    suspend fun setDone(done: Boolean, chatId: String, listId: String, itemId: String, uid: String) {
        try {
            items(chatId, listId).document(itemId).update(
                mapOf(
                    "done" to done,
                    "doneBy" to if (done) uid else FieldValue.delete(),
                    "doneAt" to if (done) FieldValue.serverTimestamp() else FieldValue.delete(),
                ),
            ).await()
        } catch (error: FirebaseFirestoreException) {
            // Someone else removed the item meanwhile. The listener takes it off the screen.
            if (error.code != FirebaseFirestoreException.Code.NOT_FOUND) throw error
        }
    }

    suspend fun removeItem(chatId: String, listId: String, itemId: String) {
        items(chatId, listId).document(itemId).delete().await()
    }
}

/**
 * Like [listReading], but once there was something, empty means empty also without a connection:
 * the person just removed the last one.
 */
class LocalListReadings<T> {
    private var isKnown = false

    fun next(list: List<T>, fromCache: Boolean): Reading<List<T>> {
        if (list.isNotEmpty() || !fromCache) isKnown = true
        return if (isKnown) Reading.Value(list, fromCache) else Reading.Unresolved
    }
}
