package com.ktw.circumvent.data

import com.google.android.gms.tasks.Task
import com.google.firebase.Timestamp
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldPath
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.QuerySnapshot
import com.google.firebase.firestore.WriteBatch
import com.google.firebase.functions.FirebaseFunctions
import com.google.firebase.storage.FirebaseStorage
import com.google.firebase.storage.StorageMetadata
import com.ktw.circumvent.model.BackgroundArea
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GifAttachment
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.model.ThreadStyle
import com.ktw.circumvent.util.MessageMentions
import com.ktw.circumvent.util.ChatBackgroundPaths
import com.ktw.circumvent.util.ChatIdentity
import com.ktw.circumvent.util.DirectoryPerson
import com.ktw.circumvent.util.GifMessage
import com.ktw.circumvent.util.MediaException
import com.ktw.circumvent.util.MediaMessageDraft
import com.ktw.circumvent.util.FormattedText
import com.ktw.circumvent.util.MessageCipher
import com.ktw.circumvent.util.MessageCursor
import com.ktw.circumvent.util.MessageDeletion
import com.ktw.circumvent.util.MessagePageSnapshot
import com.ktw.circumvent.util.MessagePager
import com.ktw.circumvent.util.MessageRange
import com.ktw.circumvent.util.ReadReceiptLogic
import com.ktw.circumvent.util.UnreadSpan
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import java.util.Date

class ChatRepository(
    private val db: FirebaseFirestore = FirebaseFirestore.getInstance(),
    private val functions: FirebaseFunctions = FirebaseFunctions.getInstance(),
    private val keys: ChatKeys = ChatKeys.shared,
    private val delivered: DeliveredMessages = DeliveredMessages.shared,
) {
    // Metadata changes are included in these listeners because they tell when the server has
    // confirmed the local copy. An error ends the flow; see `keepListening`.

    fun observeChats(uid: String): Flow<Reading<List<Chat>>> = callbackFlow<QuerySnapshot> {
        val registration = db.collection("chats")
            .whereArrayContains("memberIds", uid)
            .orderBy("updatedAt", Query.Direction.DESCENDING)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("Chats are unavailable."))
                    return@addSnapshotListener
                }
                trySend(snapshot)
            }
        awaitClose { registration.remove() }
    }.readWith(keys) { snapshot ->
        val chats = snapshot.documents.mapNotNull { document ->
            document.estimatedData?.let { FirestoreMapper.chat(document.id, it, keys) }
        }
        listReading(ChatIdentity.sortedChats(chats), snapshot.metadata.isFromCache)
    }

    /** Null once the server says the chat is gone. */
    fun observeChat(chatId: String): Flow<Reading<Chat?>> = callbackFlow<DocumentSnapshot> {
        val registration = db.collection("chats").document(chatId)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("The chat is unavailable."))
                    return@addSnapshotListener
                }
                trySend(snapshot)
            }
        awaitClose { registration.remove() }
    }.readWith(keys) { snapshot ->
        val data = snapshot.estimatedData
        val chat = data?.let { FirestoreMapper.chat(chatId, it, keys) }
        documentReading(chat, exists = data != null, fromCache = snapshot.metadata.isFromCache)
    }

    /**
     * Listens to one part of a chat's messages in [scope] and returns how to stop. [MessagePager]
     * puts the parts together. After an error it listens again; [onProblem] is as in
     * [keepListening], for the newest messages only.
     */
    fun listenToMessages(
        chatId: String,
        range: MessageRange,
        scope: CoroutineScope,
        onProblem: (String?) -> Unit,
        onChange: (MessagePageSnapshot) -> Unit,
    ): () -> Unit {
        val isOlderPage = range is MessageRange.Before
        val job = scope.launch {
            delivered.applyTo(observeMessages(chatId, range))
                .keepListening { if (!isOlderPage) onProblem(it) }
                .collect { onChange(it) }
        }
        return { job.cancel() }
    }

    private fun observeMessages(
        chatId: String,
        range: MessageRange,
    ): Flow<Reading<MessagePageSnapshot>> = callbackFlow<QuerySnapshot> {
        val registration = messagesQuery(chatId, range)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("Messages are unavailable."))
                    return@addSnapshotListener
                }
                trySend(snapshot)
            }
        awaitClose { registration.remove() }
    }.readWith(keys) { snapshot ->
        val documents = snapshot.documents
        val fromCache = snapshot.metadata.isFromCache
        val page = MessagePageSnapshot(
            messages = documents.mapNotNull { document ->
                document.estimatedData?.let { data ->
                    FirestoreMapper.message(
                        id = document.id,
                        chatId = chatId,
                        data = data,
                        // `data` leaves an unconfirmed server timestamp null.
                        isSending = document.metadata.hasPendingWrites() &&
                            FirestoreMapper.isAwaitingServer(document.data.orEmpty()),
                        keys = keys,
                    )
                }
            },
            documentCount = documents.size,
            // Null while the server hasn't stamped a message that is still being sent.
            oldest = documents.firstOrNull()?.let { document ->
                document.getTimestamp("createdAt")?.let { MessageCursor(document.id, it) }
            },
            isFromCache = fromCache,
        )
        // MessagePager itself waits for the server before it takes an older page from this phone.
        val isUnresolved = documents.isEmpty() && fromCache && range !is MessageRange.Before
        if (isUnresolved) Reading.Unresolved else Reading.Value(page, fromCache)
    }

    /** How many messages [uid] hasn't read, up to [ReadReceiptLogic.MAX_UNREAD_COUNT] and one more. */
    fun observeUnreadCount(span: UnreadSpan, uid: String): Flow<Reading<Int>> {
        val range = MessageRange.Newest(ReadReceiptLogic.MAX_UNREAD_COUNT + 1, span.readAtEpochMs)
        return observeMessages(span.chatId, range).map { reading ->
            when (reading) {
                is Reading.Value -> Reading.Value(
                    ReadReceiptLogic.unreadCount(reading.value.messages, span.readAtEpochMs, uid),
                    reading.fromCache,
                )
                Reading.Unresolved -> Reading.Unresolved
            }
        }
    }

    /** One message, for a bookmark. Null once the server says it doesn't exist. */
    fun observeMessage(chatId: String, messageId: String): Flow<Reading<Message?>> = callbackFlow<DocumentSnapshot> {
        val registration = db.collection("chats").document(chatId).collection("messages").document(messageId)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (snapshot == null) {
                    close(error ?: IllegalStateException("The message is unavailable."))
                    return@addSnapshotListener
                }
                trySend(snapshot)
            }
        awaitClose { registration.remove() }
    }.readWith(keys) { snapshot ->
        val data = snapshot.estimatedData
        val message = data?.let { FirestoreMapper.message(messageId, chatId, it, keys = keys) }
        documentReading(message, exists = data != null, fromCache = snapshot.metadata.isFromCache)
    }

    private fun messagesQuery(chatId: String, range: MessageRange): Query {
        // The ID breaks ties between messages with the same time, so a page can't skip one.
        val ordered = db.collection("chats").document(chatId).collection("messages")
            .orderBy("createdAt", Query.Direction.ASCENDING)
            .orderBy(FieldPath.documentId(), Query.Direction.ASCENDING)
        return when (range) {
            is MessageRange.Newest -> {
                val start = range.afterEpochMs?.let { Timestamp(Date(it)) }
                (if (start == null) ordered else ordered.startAfter(start)).limitToLast(range.limit.toLong())
            }
            is MessageRange.From -> ordered.startAt(range.start.createdAt, range.start.id)
            is MessageRange.Before ->
                ordered.endBefore(range.end.createdAt, range.end.id).limitToLast(range.limit.toLong())
        }
    }

    /** Groups [uid] is invited to and hasn't answered yet, newest first. */
    fun observeMyInvites(uid: String): Flow<Reading<List<GroupInvite>>> =
        observeInvites(db.collectionGroup("invites").whereEqualTo("uid", uid))

    /** People invited to a group who haven't answered yet. Members only. */
    fun observeInvites(chatId: String): Flow<Reading<List<GroupInvite>>> =
        observeInvites(db.collection("chats").document(chatId).collection("invites"))

    private fun observeInvites(query: Query): Flow<Reading<List<GroupInvite>>> = callbackFlow {
        val registration = query.addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("Invites are unavailable."))
                return@addSnapshotListener
            }
            val invites = snapshot.documents
                .mapNotNull { document -> document.estimatedData?.let(FirestoreMapper::groupInvite) }
                .sortedByDescending { it.createdAtEpochMs }
            trySend(listReading(invites, snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }

    /**
     * Opens the 1:1 chat with one person, or creates a group. A new group starts with only the
     * current user in it; the recipients get an invite and join when they accept.
     */
    suspend fun openOrCreateChat(
        currentUid: String,
        currentDisplayName: String?,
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
            return openOrCreate(
                read = { ref.get().await().estimatedData?.let { FirestoreMapper.chat(chatId, it, keys) } },
                create = {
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
                },
            ) ?: Chat(
                id = chatId,
                memberIds = memberIds,
                isGroup = false,
                dmKey = chatId,
                createdBy = currentUid,
                createdAtEpochMs = System.currentTimeMillis(),
                updatedAtEpochMs = System.currentTimeMillis(),
            )
        }

        val title = ChatIdentity.resolvedGroupTitle(groupTitle, listOf(currentDisplayName) + unique.map { it.displayName })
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

    /** Sends a GIF: a text message that says "GIF", with the GIF attached. See [GifMessage]. */
    suspend fun sendGif(chatId: String, senderId: String, gif: GifAttachment) = sendText(
        chatId,
        senderId,
        GifMessage.FALLBACK_TEXT,
        extra = mapOf(GifMessage.FIELD to GifMessage.fields(gif)),
        // The rules check the text.
        isEncrypted = false,
    )

    /** @param mentions uid -> name for the members mentioned in [text]; see `MessageMentions`. */
    suspend fun sendText(
        chatId: String,
        senderId: String,
        text: FormattedText,
        effect: MessageEffect? = null,
        mentions: Map<String, String> = emptyMap(),
        id: String = newMessageId(chatId),
    ) {
        val trimmed = text.trimmed()
        val extra = buildMap {
            trimmed.toWire()?.let { put("formatting", it) }
            effect?.let { put("celebration", it.wireValue) }
            if (mentions.isNotEmpty()) put(MessageMentions.FIELD, mentions)
        }
        sendText(chatId, senderId, trimmed.text, extra, id = id)
    }

    private suspend fun sendText(
        chatId: String,
        senderId: String,
        text: String,
        extra: Map<String, Any>,
        isEncrypted: Boolean = true,
        id: String = newMessageId(chatId),
    ) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        commitWithKey(chatId, needsKey = isEncrypted) {
            textBatch(chatId, id, senderId, trimmed, extra) { if (isEncrypted) keys.textToStore(it, chatId) else it }
                .commitMessage(id)
        }
    }

    /**
     * Runs [commit] once the chat's key is here, or after a moment without it. Leaving the chat
     * during that moment doesn't stop the message; Firestore keeps it from then on.
     */
    private suspend fun commitWithKey(chatId: String, needsKey: Boolean = true, commit: () -> Task<Void>) {
        withContext(NonCancellable) {
            if (needsKey) keys.prepare(chatId)
            commit()
        }.await()
    }

    /** Commits a new message. That the server has it is noted even if the chat was left meanwhile. */
    private fun WriteBatch.commitMessage(id: String): Task<Void> =
        commit().addOnSuccessListener { delivered.add(id) }

    private fun textBatch(
        chatId: String,
        messageId: String,
        senderId: String,
        text: String,
        extra: Map<String, Any>,
        stored: (String) -> String,
    ): WriteBatch {
        val chatRef = db.collection("chats").document(chatId)
        val messageRef = chatRef.collection("messages").document(messageId)
        val batch = db.batch()
        batch.set(
            messageRef,
            mapOf(
                "senderId" to senderId,
                "type" to MessageType.TEXT.wireValue,
                "text" to stored(text),
                "createdAt" to FieldValue.serverTimestamp(),
            ) + extra,
        )
        batch.update(
            chatRef,
            mapOf(
                "lastMessageText" to stored(MessageCipher.preview(text)),
                "lastMessageSenderId" to senderId,
                "lastMessageAt" to FieldValue.serverTimestamp(),
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        )
        return batch
    }

    /** Reserved before uploading, so a message and its files share one id. */
    fun newMessageId(chatId: String): String =
        db.collection("chats").document(chatId).collection("messages").document().id

    /** Writes a photo or video message once its files are uploaded. */
    suspend fun sendMedia(draft: MediaMessageDraft) {
        val chatRef = db.collection("chats").document(draft.chatId)
        val batch = db.batch()
        batch.set(
            chatRef.collection("messages").document(draft.objectId),
            draft.messageFields() + ("createdAt" to FieldValue.serverTimestamp()),
        )
        batch.update(
            chatRef,
            mapOf(
                "lastMessageText" to draft.kind.previewText,
                "lastMessageSenderId" to draft.senderId,
                "lastMessageAt" to FieldValue.serverTimestamp(),
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        )
        batch.commitMessage(draft.objectId).await()
    }

    /**
     * Not on the chat's own document: every member's chat list listens to that, so each change
     * there costs a read per member. Only call when `TypingPulse` says there is something to write.
     */
    suspend fun setTyping(chatId: String, uid: String, isTyping: Boolean) {
        val document = typing(chatId).document(uid)
        if (isTyping) {
            document.set(mapOf("updatedAt" to FieldValue.serverTimestamp())).await()
        } else {
            document.delete().await()
        }
    }

    /** uid -> when they last typed. For the open chat only, never the chat list. */
    fun observeTyping(chatId: String): Flow<Reading<Map<String, Long>>> = callbackFlow {
        val registration = typing(chatId).addSnapshotListener { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("Typing is unavailable."))
                return@addSnapshotListener
            }
            val typingAt = snapshot.documents
                .mapNotNull { document -> FirestoreMapper.typingAt(document.estimatedData)?.let { document.id to it } }
                .toMap()
            trySend(Reading.Value(typingAt, snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }

    private fun typing(chatId: String) = db.collection("chats").document(chatId).collection("typing")

    /** Only when there is something to mark; see `ReadReceiptLogic.needsMarkRead`. */
    suspend fun markRead(chatId: String, uid: String) {
        db.collection("chats").document(chatId).update(
            mapOf("lastReadAt.$uid" to FieldValue.serverTimestamp()),
        ).await()
    }

    /** Leaves `lastReadAt` alone, so nobody's "Read" goes away. The next [markRead] ends it. */
    suspend fun markUnread(chatId: String, uid: String) {
        db.collection("chats").document(chatId).update(
            mapOf("markedUnreadAt.$uid" to FieldValue.serverTimestamp()),
        ).await()
    }

    /**
     * Takes [chat] off [uid]'s list until its next message; nothing is deleted. The time comes from
     * the last message seen here, not from the server: hidden while offline, the chat would
     * otherwise also hide messages that arrived before this reached the server.
     */
    suspend fun hide(chat: Chat, uid: String) {
        // Firestore's times are finer than the app's, so the next millisecond is surely not before it.
        val hiddenAt = chat.lastMessageAtEpochMs?.let { Timestamp(Date(it + 1)) } ?: FieldValue.serverTimestamp()
        db.collection("chats").document(chat.id).update(mapOf("hiddenAt.$uid" to hiddenAt)).await()
    }

    suspend fun unhide(chatId: String, uid: String) {
        db.collection("chats").document(chatId).update(
            mapOf("hiddenAt.$uid" to FieldValue.delete()),
        ).await()
    }

    suspend fun setMuted(chatId: String, uid: String, muted: Boolean) {
        db.collection("chats").document(chatId).update(
            mapOf("mutedBy.$uid" to muted),
        ).await()
    }

    /** What [uid] is called in this chat; null goes back to the name on their profile. */
    suspend fun setDisplayName(chatId: String, uid: String, name: String?) {
        db.collection("chats").document(chatId).update(
            mapOf("memberDisplayNames.$uid" to (name ?: FieldValue.delete())),
        ).await()
    }

    /**
     * Sets the thread style for everyone in the chat. Leaves `updatedAt` alone (the rules require
     * it) so a style change doesn't move the chat up everyone's list.
     */
    suspend fun setThreadStyle(chatId: String, style: ThreadStyle) {
        db.collection("chats").document(chatId).update(mapOf("threadStyle" to style.wireValue)).await()
    }

    /**
     * Uploads [jpeg] and makes it the background for everyone in the chat, with [area] in view on
     * every screen (null for the center).
     */
    suspend fun setBackground(chatId: String, jpeg: ByteArray, area: BackgroundArea?) {
        val path = ChatBackgroundPaths.newPath(chatId)
        val upload = FirebaseStorage.getInstance().getReference(path)
            .putBytes(jpeg, StorageMetadata.Builder().setContentType("image/jpeg").build())
        try {
            // Without a connection Firebase would keep trying for 10 minutes.
            withTimeout(BACKGROUND_UPLOAD_MS) { upload.await() }
        } catch (error: TimeoutCancellationException) {
            upload.cancel()
            throw MediaException("Upload timed out. Check your connection and try again.", cause = error)
        }
        // Before the chat points at it, so this phone doesn't download it again.
        ChatBackgroundStore.shared.store(jpeg, path, chatId)
        try {
            replaceBackground(chatId, path, area)
        } catch (error: Exception) {
            deleteFile(path)
            throw error
        }
    }

    suspend fun removeBackground(chatId: String) = replaceBackground(chatId, path = null, area = null)

    /**
     * Changes the background and deletes the photo it replaced. A transaction, so when two people
     * change it at once each deletes a different old photo and none is left behind. Like the thread
     * style it leaves `updatedAt` alone, as the rules require.
     */
    private suspend fun replaceBackground(chatId: String, path: String?, area: BackgroundArea?) {
        val ref = db.collection("chats").document(chatId)
        val fields = mapOf(
            "backgroundPath" to (path ?: FieldValue.delete()),
            "backgroundArea" to (if (path != null && area != null) area.wire(path) else FieldValue.delete()),
        )
        val previous = db.runTransaction { transaction ->
            val before = transaction.get(ref).get("backgroundPath")
            transaction.update(ref, fields)
            before
        }.await()
        ChatBackgroundPaths.validated(previous, chatId)?.takeIf { it != path }?.let { deleteFile(it) }
    }

    /** If this fails, only an unused file is left behind. */
    private suspend fun deleteFile(path: String) {
        runCatching { FirebaseStorage.getInstance().getReference(path).delete().await() }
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

    /** [uid] listened to someone else's voice message. The rules accept only the first time. */
    suspend fun markPlayed(chatId: String, messageId: String, uid: String) {
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .update(mapOf("playedBy.$uid" to FieldValue.serverTimestamp()))
            .await()
    }

    /**
     * Replaces the text and effect of the user's own message and marks it edited; when it was the chat's
     * latest message, the same batch replaces the chat list preview. No push is sent.
     *
     * @param chatPreview Null leaves the chat list preview as it is.
     */
    suspend fun editText(message: Message, newText: FormattedText, effect: MessageEffect?, chatPreview: String?) =
        commitWithKey(message.chatId) { editBatch(message, newText, effect, chatPreview).commit() }

    private fun editBatch(
        message: Message,
        newText: FormattedText,
        effect: MessageEffect?,
        chatPreview: String?,
    ): WriteBatch {
        val chatRef = db.collection("chats").document(message.chatId)
        val batch = db.batch()
        batch.update(
            chatRef.collection("messages").document(message.id),
            mapOf(
                "text" to keys.textToStore(newText.text, message.chatId),
                "formatting" to (newText.toWire() ?: FieldValue.delete()),
                "editedAt" to FieldValue.serverTimestamp(),
            ) + if (effect == message.effect) {
                // Also keeps one that only a newer app version knows.
                emptyMap()
            } else {
                mapOf("celebration" to (effect?.wireValue ?: FieldValue.delete()))
            },
        )
        if (chatPreview != null) {
            batch.update(
                chatRef,
                mapOf(
                    "lastMessageText" to keys.textToStore(chatPreview, message.chatId),
                    "updatedAt" to FieldValue.serverTimestamp(),
                ),
            )
        }
        return batch
    }

    /**
     * Deletes [message] for everyone: one batch clears its content, marks it deleted, removes its
     * pin and, when it was the chat's latest message, replaces the chat list preview. Then removes
     * its files, which can fail unnoticed: Storage rules refuse to show a deleted message's files.
     *
     * @param chatPreview Null leaves the chat list preview as it is.
     */
    suspend fun deleteForEveryone(message: Message, uid: String, chatPreview: String?) {
        if (!MessageDeletion.canDelete(message, uid)) return
        val chatRef = db.collection("chats").document(message.chatId)
        val fields = MessageDeletion.clearedFields.associateWith<String, Any> { FieldValue.delete() } + mapOf(
            "deleted" to true,
            "deletedAt" to FieldValue.serverTimestamp(),
            "deletedBy" to uid,
        )
        suspend fun commit(preview: String?) {
            val batch = db.batch()
            batch.update(chatRef.collection("messages").document(message.id), fields)
            // Always: someone may have pinned it a moment ago. No pin is fine too.
            batch.delete(chatRef.collection("pins").document(message.id))
            if (preview != null) {
                batch.update(
                    chatRef,
                    mapOf(
                        "lastMessageText" to preview,
                        "updatedAt" to FieldValue.serverTimestamp(),
                    ),
                )
            }
            batch.commit().await()
        }
        try {
            commit(chatPreview)
        } catch (error: FirebaseFirestoreException) {
            if (chatPreview == null || error.code != FirebaseFirestoreException.Code.PERMISSION_DENIED) throw error
            // In a 1:1 chat where someone is blocked, the rules allow only this fixed preview.
            commit(MessageDeletion.DELETED_LABEL)
        }
        MessageDeletion.storagePathsToDelete(message).forEach { path ->
            deleteFile(path)
        }
    }

    /** [title] comes from [ChatIdentity.resolvedGroupTitle], so it is never blank or too long. */
    suspend fun renameGroup(chatId: String, title: String) {
        db.collection("chats").document(chatId).update(
            mapOf(
                "title" to title,
                "updatedAt" to FieldValue.serverTimestamp(),
            ),
        ).await()
    }

    /** People on Yak Yak whose name matches, without their phone numbers. */
    suspend fun searchPeople(query: String): List<DirectoryPerson> {
        val response = functions.getHttpsCallable("searchUsersByName")
            .call(mapOf("query" to query))
            .await()
        return FirestoreMapper.directoryPeople(response.getData())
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

    /**
     * Removes someone else from a group. The rules allow it only for the group's creator.
     * A transaction, so a member who joined or left meanwhile isn't undone; does nothing if the
     * person is already gone.
     */
    suspend fun removeMember(chatId: String, uid: String) {
        val ref = db.collection("chats").document(chatId)
        db.runTransaction { transaction ->
            val memberIds = transaction.get(ref).get("memberIds") as? List<*>
            if (memberIds != null && uid in memberIds) transaction.update(ref, withoutMember(uid))
            null
        }.await()
    }

    /**
     * A transaction, so it only succeeds once the server has it. Offline it fails instead of
     * waiting forever, and nothing on this phone looks like you left until you have.
     */
    suspend fun leaveGroup(chat: Chat, uid: String) {
        if (!chat.isGroup) return
        val ref = db.collection("chats").document(chat.id)
        db.runTransaction { transaction ->
            transaction.update(ref, withoutMember(uid))
            null
        }.await()
    }

    private fun withoutMember(uid: String): Map<String, Any> = mapOf(
        "memberIds" to FieldValue.arrayRemove(uid),
        // Phone numbers stored by older app versions.
        "memberPhones.$uid" to FieldValue.delete(),
        "updatedAt" to FieldValue.serverTimestamp(),
    )

    private companion object {
        const val BACKGROUND_UPLOAD_MS = 120_000L
    }
}
