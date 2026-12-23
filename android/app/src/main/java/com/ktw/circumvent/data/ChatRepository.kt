package com.ktw.circumvent.data

import com.google.firebase.firestore.FieldPath
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Query
import com.google.firebase.functions.FirebaseFunctions
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.MessageCursor
import com.ktw.circumvent.util.MessagePageSnapshot
import com.ktw.circumvent.util.MessagePager
import com.ktw.circumvent.util.MessageRange
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

class ChatRepository(
    private val db: FirebaseFirestore = FirebaseFirestore.getInstance(),
    private val functions: FirebaseFunctions = FirebaseFunctions.getInstance(),
) {
    fun observeChats(uid: String): Flow<List<Chat>> = callbackFlow {
        val registration: ListenerRegistration = db.collection("chats")
            .whereArrayContains("memberIds", uid)
            .orderBy("updatedAt", Query.Direction.DESCENDING)
            .addSnapshotListener { snapshot, _ ->
                val chats = snapshot?.documents.orEmpty().mapNotNull { document ->
                    document.data?.let { FirestoreMapper.chat(document.id, it) }
                }
                trySend(ChatIdentity.sortedChats(chats))
            }
        awaitClose { registration.remove() }
    }

    fun observeChat(chatId: String): Flow<Chat?> = callbackFlow {
        val registration = db.collection("chats").document(chatId)
            .addSnapshotListener { snapshot, _ ->
                val data = snapshot?.data
                trySend(if (snapshot?.exists() == true && data != null) FirestoreMapper.chat(chatId, data) else null)
            }
        awaitClose { registration.remove() }
    }

    /**
     * Listens to one part of a chat's messages and returns how to stop. [MessagePager] puts the
     * parts together.
     */
    fun listenToMessages(
        chatId: String,
        range: MessageRange,
        onChange: (MessagePageSnapshot) -> Unit,
    ): () -> Unit {
        // Metadata changes too: they tell when the server has confirmed the local copy.
        val registration = messagesQuery(chatId, range)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, _ ->
                // An error (e.g. no longer a member) is not "no messages": keep what is shown.
                if (snapshot == null) return@addSnapshotListener
                val documents = snapshot.documents
                onChange(
                    MessagePageSnapshot(
                        messages = documents.mapNotNull { document ->
                            document.data?.let { FirestoreMapper.message(document.id, chatId, it) }
                        },
                        documentCount = documents.size,
                        // Null while the server hasn't stamped a message that is still being sent.
                        oldest = documents.firstOrNull()?.let { document ->
                            document.getTimestamp("createdAt")?.let { MessageCursor(document.id, it) }
                        },
                        isFromCache = snapshot.metadata.isFromCache,
                    ),
                )
            }
        return { registration.remove() }
    }

    private fun messagesQuery(chatId: String, range: MessageRange): Query {
        // The ID breaks ties between messages with the same time, so a page can't skip one.
        val ordered = db.collection("chats").document(chatId).collection("messages")
            .orderBy("createdAt", Query.Direction.ASCENDING)
            .orderBy(FieldPath.documentId(), Query.Direction.ASCENDING)
        return when (range) {
            is MessageRange.Newest -> ordered.limitToLast(range.limit.toLong())
            is MessageRange.From -> ordered.startAt(range.start.createdAt, range.start.id)
            is MessageRange.Before ->
                ordered.endBefore(range.end.createdAt, range.end.id).limitToLast(range.limit.toLong())
        }
    }

    /** Groups [uid] is invited to and hasn't answered yet, newest first. */
    fun observeMyInvites(uid: String): Flow<List<GroupInvite>> =
        observeInvites(db.collectionGroup("invites").whereEqualTo("uid", uid))

    /** People invited to a group who haven't answered yet. Members only. */
    fun observeInvites(chatId: String): Flow<List<GroupInvite>> =
        observeInvites(db.collection("chats").document(chatId).collection("invites"))

    private fun observeInvites(query: Query): Flow<List<GroupInvite>> = callbackFlow {
        val registration = query.addSnapshotListener { snapshot, _ ->
            if (snapshot == null) return@addSnapshotListener
            trySend(
                snapshot.documents
                    .mapNotNull { document -> document.data?.let(FirestoreMapper::groupInvite) }
                    .sortedByDescending { it.createdAtEpochMs },
            )
        }
        awaitClose { registration.remove() }
    }

    /**
     * Opens the 1:1 chat with one person, or creates a group. A new group starts with only the
     * current user in it; the recipients get an invite and join when they accept.
     */
    suspend fun openOrCreateChat(
        currentUid: String,
        recipients: List<PhoneLookup>,
        groupTitle: String?,
    ): Chat {
        val unique = recipients.distinctBy { it.uid }.filter { it.uid != currentUid }
        require(unique.isNotEmpty()) {
            if (recipients.any { it.uid == currentUid }) "Choose someone other than yourself."
            else "Add at least one family member."
        }

        val trimmedTitle = groupTitle?.trim().orEmpty()
        val named = trimmedTitle.isNotEmpty()
        val isGroup = unique.size > 1 || named

        if (!isGroup) {
            val memberIds = ChatIdentity.sortedMemberIds(listOf(currentUid) + unique.map { it.uid })
            val chatId = ChatIdentity.dmKey(memberIds[0], memberIds[1])
            val ref = db.collection("chats").document(chatId)
            val existing = ref.get().await()
            existing.data?.let { data ->
                FirestoreMapper.chat(chatId, data)?.let { return it }
            }
            try {
                ref.set(
                    mapOf(
                        "memberIds" to memberIds,
                        "isGroup" to false,
                        "dmKey" to chatId,
                        "createdBy" to currentUid,
                        "createdAt" to FieldValue.serverTimestamp(),
                        "updatedAt" to FieldValue.serverTimestamp(),
                    ),
                ).await()
            } catch (error: Exception) {
                val raced = ref.get().await()
                raced.data?.let { data ->
                    FirestoreMapper.chat(chatId, data)?.let { return it }
                }
                throw error
            }
            val created = ref.get().await()
            return created.data?.let { FirestoreMapper.chat(chatId, it) }
                ?: Chat(
                    id = chatId,
                    memberIds = memberIds,
                    isGroup = false,
                    dmKey = chatId,
                    createdBy = currentUid,
                    createdAtEpochMs = System.currentTimeMillis(),
                    updatedAtEpochMs = System.currentTimeMillis(),
                )
        }

        val title = trimmedTitle.ifEmpty { ChatIdentity.defaultGroupTitle(unique.map { it.displayName }) }.take(80)
        val response = functions.getHttpsCallable("createGroup")
            .call(mapOf("title" to title, "uids" to unique.map { it.uid }))
            .await()
        val chatId = checkNotNull((response.getData() as? Map<*, *>)?.get("chatId") as? String) {
            "Couldn't create the group. Try again."
        }
        return Chat(
            id = chatId,
            memberIds = listOf(currentUid),
            isGroup = true,
            title = title,
            createdBy = currentUid,
            createdAtEpochMs = System.currentTimeMillis(),
            updatedAtEpochMs = System.currentTimeMillis(),
        )
    }

    suspend fun sendText(chatId: String, senderId: String, text: String) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        val chatRef = db.collection("chats").document(chatId)
        val messageRef = chatRef.collection("messages").document()
        val batch = db.batch()
        batch.set(
            messageRef,
            mapOf(
                "senderId" to senderId,
                "type" to MessageType.TEXT.wireValue,
                "text" to trimmed,
                "createdAt" to FieldValue.serverTimestamp(),
            ),
        )
        batch.update(
            chatRef,
            mapOf(
                "lastMessageText" to trimmed.take(280),
                "lastMessageSenderId" to senderId,
                "lastMessageAt" to FieldValue.serverTimestamp(),
                "updatedAt" to FieldValue.serverTimestamp(),
                "typingAt.$senderId" to FieldValue.delete(),
            ),
        )
        batch.commit().await()
    }

    suspend fun setTyping(chatId: String, uid: String, isTyping: Boolean) {
        val update = if (isTyping) {
            mapOf("typingAt.$uid" to FieldValue.serverTimestamp())
        } else {
            mapOf("typingAt.$uid" to FieldValue.delete())
        }
        db.collection("chats").document(chatId).update(update).await()
    }

    suspend fun markRead(chatId: String, uid: String) {
        db.collection("chats").document(chatId).update(
            mapOf("lastReadAt.$uid" to FieldValue.serverTimestamp()),
        ).await()
    }

    suspend fun setMuted(chatId: String, uid: String, muted: Boolean) {
        db.collection("chats").document(chatId).update(
            mapOf("mutedBy.$uid" to muted),
        ).await()
    }

    suspend fun setReaction(chatId: String, messageId: String, uid: String, tapback: com.ktw.circumvent.model.Tapback?) {
        val messageRef = db.collection("chats").document(chatId).collection("messages").document(messageId)
        val update = if (tapback == null) {
            mapOf("reactions.$uid" to FieldValue.delete())
        } else {
            mapOf("reactions.$uid" to tapback.wireValue)
        }
        messageRef.update(update).await()
    }

    suspend fun renameGroup(chatId: String, title: String) {
        val trimmed = title.trim()
        if (trimmed.isEmpty()) return
        db.collection("chats").document(chatId).update(
            mapOf(
                "title" to trimmed.take(80),
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        ).await()
    }

    /** Invites someone to a group. They become a member only if they accept. */
    suspend fun invite(chatId: String, uid: String) {
        functions.getHttpsCallable("inviteToGroup")
            .call(mapOf("chatId" to chatId, "uids" to listOf(uid)))
            .await()
    }

    /** Joins the group, or declines the invite. */
    suspend fun answerInvite(chatId: String, accept: Boolean) {
        functions.getHttpsCallable("respondToGroupInvite")
            .call(mapOf("chatId" to chatId, "accept" to accept))
            .await()
    }

    suspend fun leaveGroup(chat: Chat, uid: String) {
        if (!chat.isGroup) return
        db.collection("chats").document(chat.id).update(
            mapOf(
                "memberIds" to FieldValue.arrayRemove(uid),
                // Phone numbers stored by older app versions.
                "memberPhones.$uid" to FieldValue.delete(),
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        ).await()
    }
}
