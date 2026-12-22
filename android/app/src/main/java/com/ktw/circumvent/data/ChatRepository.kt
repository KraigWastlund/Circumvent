package com.ktw.circumvent.data

import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Query
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.util.ChatIdentity
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

class ChatRepository(
    private val db: FirebaseFirestore = FirebaseFirestore.getInstance(),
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

    fun observeMessages(chatId: String): Flow<List<Message>> = callbackFlow {
        val registration = db.collection("chats").document(chatId).collection("messages")
            .orderBy("createdAt", Query.Direction.ASCENDING)
            .addSnapshotListener { snapshot, _ ->
                val messages = snapshot?.documents.orEmpty().mapNotNull { document ->
                    document.data?.let { FirestoreMapper.message(document.id, chatId, it) }
                }
                trySend(messages)
            }
        awaitClose { registration.remove() }
    }

    suspend fun openOrCreateChat(
        currentUid: String,
        currentPhone: String,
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
        val memberIds = ChatIdentity.sortedMemberIds(listOf(currentUid) + unique.map { it.uid })
        val memberPhones = mutableMapOf(currentUid to currentPhone)
        unique.forEach { memberPhones[it.uid] = it.e164 }

        if (!isGroup) {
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
                        "memberPhones" to memberPhones,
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
                    memberPhones = memberPhones,
                    isGroup = false,
                    dmKey = chatId,
                    createdBy = currentUid,
                    createdAtEpochMs = System.currentTimeMillis(),
                    updatedAtEpochMs = System.currentTimeMillis(),
                )
        }

        val ref = db.collection("chats").document()
        val payload = mutableMapOf<String, Any>(
            "memberIds" to memberIds,
            "memberPhones" to memberPhones,
            "isGroup" to true,
            "createdBy" to currentUid,
            "createdAt" to FieldValue.serverTimestamp(),
            "updatedAt" to FieldValue.serverTimestamp(),
        )
        if (named) payload["title"] = trimmedTitle.take(80)
        ref.set(payload).await()
        return Chat(
            id = ref.id,
            memberIds = memberIds,
            memberPhones = memberPhones,
            isGroup = true,
            title = trimmedTitle.ifBlank { null },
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

    suspend fun addMember(chat: Chat, lookup: PhoneLookup) {
        if (!chat.isGroup || chat.memberIds.contains(lookup.uid)) return
        db.collection("chats").document(chat.id).update(
            mapOf(
                "memberIds" to (chat.memberIds + lookup.uid),
                "memberPhones" to (chat.memberPhones + (lookup.uid to lookup.e164)),
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        ).await()
    }

    suspend fun leaveGroup(chat: Chat, uid: String) {
        if (!chat.isGroup) return
        db.collection("chats").document(chat.id).update(
            mapOf(
                "memberIds" to chat.memberIds.filterNot { it == uid },
                "memberPhones" to chat.memberPhones.filterKeys { it != uid },
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        ).await()
    }
}
