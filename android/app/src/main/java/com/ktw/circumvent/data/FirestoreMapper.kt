package com.ktw.circumvent.data

import com.google.firebase.Timestamp
import com.google.firebase.firestore.DocumentSnapshot
import com.ktw.circumvent.model.AvatarPalette
import com.ktw.circumvent.model.BackgroundArea
import com.ktw.circumvent.model.Bookmark
import com.ktw.circumvent.model.Chat
import com.ktw.circumvent.model.GroupInvite
import com.ktw.circumvent.model.Message
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.model.MessageType
import com.ktw.circumvent.model.PhoneLookup
import com.ktw.circumvent.model.PinnedChats
import com.ktw.circumvent.model.PublicProfile
import com.ktw.circumvent.model.ReadReceipt
import com.ktw.circumvent.model.SharedList
import com.ktw.circumvent.model.SharedListItem
import com.ktw.circumvent.model.SharedListLink
import com.ktw.circumvent.model.Tapback
import com.ktw.circumvent.model.ThreadStyle
import com.ktw.circumvent.model.TriviaStatus
import com.ktw.circumvent.model.UserProfile
import com.ktw.circumvent.util.ChatBackgroundPaths
import com.ktw.circumvent.util.DirectoryPerson
import com.ktw.circumvent.util.GifMessage
import com.ktw.circumvent.util.MessageMentions
import com.ktw.circumvent.util.ThreadNames

/**
 * The document's fields, with this device's time standing in for server timestamps that aren't
 * confirmed yet. Plain `data` has null there, which would make the mapper drop the document
 * while a change is being saved.
 */
val DocumentSnapshot.estimatedData: Map<String, Any?>?
    get() = getData(DocumentSnapshot.ServerTimestampBehavior.ESTIMATE)

object FirestoreMapper {
    /** The `uids` of a `blocks` document. */
    fun blockedUids(data: Map<String, Any?>): List<String> =
        (data["uids"] as? List<*>).orEmpty().filterIsInstance<String>().filter(String::isNotEmpty).distinct()

    fun epochMs(value: Any?): Long? = when (value) {
        is Timestamp -> value.toDate().time
        is Number -> value.toLong()
        is java.util.Date -> value.time
        else -> null
    }

    fun stringMap(value: Any?): Map<String, String> {
        val raw = value as? Map<*, *> ?: return emptyMap()
        return raw.mapNotNull { (key, item) ->
            val k = key as? String ?: return@mapNotNull null
            val v = item as? String ?: return@mapNotNull null
            k to v
        }.toMap()
    }

    fun epochMap(value: Any?): Map<String, Long> {
        val raw = value as? Map<*, *> ?: return emptyMap()
        return raw.mapNotNull { (key, item) ->
            val k = key as? String ?: return@mapNotNull null
            val v = epochMs(item) ?: return@mapNotNull null
            k to v
        }.toMap()
    }

    /** When the person of a `chats/{chatId}/typing/{uid}` document last typed. */
    fun typingAt(data: Map<String, Any?>?): Long? = epochMs(data?.get("updatedAt"))

    fun boolMap(value: Any?): Map<String, Boolean> {
        val raw = value as? Map<*, *> ?: return emptyMap()
        return raw.mapNotNull { (key, item) ->
            val k = key as? String ?: return@mapNotNull null
            val v = item as? Boolean ?: return@mapNotNull null
            k to v
        }.toMap()
    }

    fun tapbackMap(value: Any?): Map<String, Tapback> =
        stringMap(value).mapNotNull { (uid, wire) ->
            Tapback.fromWire(wire)?.let { uid to it }
        }.toMap()

    fun chat(id: String, data: Map<String, *>, keys: ChatKeys = ChatKeys.shared): Chat? {
        val memberIds = (data["memberIds"] as? List<*>)?.mapNotNull { it as? String } ?: return null
        val createdBy = data["createdBy"] as? String ?: return null
        val createdAt = epochMs(data["createdAt"]) ?: return null
        val updatedAt = epochMs(data["updatedAt"]) ?: return null
        val typingAt = epochMap(data["typingAt"] ?: data["typing"])
        val title = data["title"] as? String
        val backgroundPath = ChatBackgroundPaths.validated(data["backgroundPath"], id)
        return Chat(
            id = id,
            memberIds = memberIds,
            isGroup = data["isGroup"] as? Boolean ?: (memberIds.size > 2 || !title.isNullOrBlank()),
            dmKey = data["dmKey"] as? String,
            title = title,
            createdBy = createdBy,
            createdAtEpochMs = createdAt,
            updatedAtEpochMs = updatedAt,
            lastMessageText = (data["lastMessageText"] as? String)?.let { keys.open(it, id) ?: "New message" },
            lastMessageSenderId = data["lastMessageSenderId"] as? String,
            lastMessageAtEpochMs = epochMs(data["lastMessageAt"]),
            typingUserIds = typingAt.keys.sorted(),
            typingAtEpochMs = typingAt,
            lastReadAtEpochMs = epochMap(data["lastReadAt"]),
            markedUnreadAtEpochMs = epochMap(data["markedUnreadAt"]),
            hiddenAtEpochMs = epochMap(data["hiddenAt"]),
            mutedBy = boolMap(data["mutedBy"]),
            memberDisplayNames = stringMap(data["memberDisplayNames"]),
            threadStyle = ThreadStyle.fromWire(data["threadStyle"] as? String),
            backgroundPath = backgroundPath,
            backgroundArea = BackgroundArea.fromWire(data["backgroundArea"], backgroundPath),
        )
    }

    fun bookmark(messageId: String, data: Map<String, *>): Bookmark? {
        val chatId = (data["chatId"] as? String)?.takeIf { it.isNotEmpty() } ?: return null
        return Bookmark(messageId, chatId, epochMs(data["createdAt"]) ?: return null)
    }

    /** Unknown column counts, such as from a later version, fall back to the default. */
    fun pinnedChats(data: Map<String, *>): PinnedChats = PinnedChats(
        chatIds = (data[PinnedChatsRepository.CHAT_IDS] as? List<*>).orEmpty()
            .filterIsInstance<String>().filter { it.isNotEmpty() }.distinct(),
        columns = (data[PinnedChatsRepository.COLUMNS] as? Number)?.toInt()
            ?.takeIf { it in PinnedChats.COLUMN_CHOICES } ?: PinnedChats.DEFAULT_COLUMNS,
    )

    fun groupInvite(data: Map<String, *>): GroupInvite? {
        val chatId = (data["chatId"] as? String)?.takeIf { it.isNotEmpty() } ?: return null
        val uid = data["uid"] as? String ?: return null
        return GroupInvite(
            chatId = chatId,
            uid = uid,
            inviterName = data["inviterName"] as? String,
            title = data["title"] as? String,
            createdAtEpochMs = epochMs(data["createdAt"]) ?: 0L,
        )
    }

    /**
     * Whether a message was written on this device and the server doesn't have it yet.
     * [rawData] must be read without estimated timestamps: `createdAt` is then null until the
     * server sets it. Unlike `hasPendingWrites`, this stays false for a delivered message that
     * only has a reaction waiting to be saved.
     */
    fun isAwaitingServer(rawData: Map<String, *>): Boolean =
        rawData.containsKey("createdAt") && rawData["createdAt"] == null

    /** Text that can't be decrypted (yet) becomes null, which shows as "New message". */
    fun message(
        id: String,
        chatId: String,
        data: Map<String, *>,
        isSending: Boolean = false,
        keys: ChatKeys = ChatKeys.shared,
    ): Message? {
        val senderId = data["senderId"] as? String ?: return null
        val wireType = data["type"] as? String ?: return null
        val createdAt = epochMs(data["createdAt"]) ?: return null
        if (data["deleted"] == true) {
            // Nothing of the content, even if some was left behind. All kinds look the same once
            // deleted, so also those this app doesn't show yet, such as voice messages.
            return Message(
                id = id,
                chatId = chatId,
                senderId = senderId,
                type = MessageType.fromWire(wireType) ?: MessageType.TEXT,
                createdAtEpochMs = createdAt,
                isDeleted = true,
                deletedAtEpochMs = epochMs(data["deletedAt"]),
                deletedBy = data["deletedBy"] as? String,
            )
        }
        val type = MessageType.fromWire(wireType) ?: return null
        val tapbacks = tapbackMap(data["reactions"] ?: data["tapbacks"])
        val readReceipts = epochMap(data["readBy"]).map { ReadReceipt(it.key, it.value) }
            .sortedBy { it.userId }
        return Message(
            id = id,
            chatId = chatId,
            senderId = senderId,
            type = type,
            text = (data["text"] as? String)?.let { keys.open(it, chatId) },
            formatting = (data["formatting"] as? String).takeIf { type == MessageType.TEXT },
            effect = MessageEffect.fromWire(data["celebration"])
                .takeIf { type == MessageType.TEXT && "gif" !in data && "poll" !in data && "game" !in data },
            mentions = if (type == MessageType.TEXT) MessageMentions.decode(data[MessageMentions.FIELD]) else emptyMap(),
            isStandIn = "gif" in data || "poll" in data || "game" in data,
            // The time itself is null until the server confirms the edit.
            isEdited = "editedAt" in data,
            mediaPath = data["mediaPath"] as? String,
            thumbnailPath = data["thumbnailPath"] as? String,
            width = (data["width"] as? Number)?.toInt(),
            height = (data["height"] as? Number)?.toInt(),
            durationSeconds = (data["durationSeconds"] as? Number)?.toDouble(),
            sizeBytes = (data["sizeBytes"] as? Number)?.toLong(),
            contentType = data["contentType"] as? String,
            waveform = data["waveform"] as? String,
            gif = if (type == MessageType.TEXT && data["deleted"] != true) GifMessage.decode(data[GifMessage.FIELD]) else null,
            game = if (type == MessageType.TEXT) GameMapper.cardKind(data["game"]) else null,
            list = if (type == MessageType.LIST_CHANGE) sharedListLink(data) else null,
            createdAtEpochMs = createdAt,
            tapbacks = tapbacks,
            readReceipts = readReceipts,
            playedAtEpochMs = if (type == MessageType.AUDIO) epochMap(data["playedBy"]) else emptyMap(),
            isSending = isSending,
        )
    }

    /** From a line about a list. Null when it doesn't name one, as when that was deleted. */
    private fun sharedListLink(data: Map<String, *>): SharedListLink? =
        (data["listId"] as? String)?.takeIf { it.isNotEmpty() }
            ?.let { SharedListLink(it, data["listTitle"] as? String ?: "List") }

    fun triviaStatus(data: Map<String, *>): TriviaStatus {
        fun count(difficulty: String) = (data[difficulty] as? Number)?.toInt() ?: 0
        return TriviaStatus(easy = count("easy"), medium = count("medium"), hard = count("hard"))
    }

    fun sharedList(id: String, data: Map<String, *>): SharedList? {
        val title = data["title"] as? String ?: return null
        val createdAt = epochMs(data["createdAt"]) ?: return null
        return SharedList(id, title, createdAt)
    }

    fun sharedListItem(id: String, data: Map<String, *>): SharedListItem? {
        val text = data["text"] as? String ?: return null
        val createdAt = epochMs(data["createdAt"]) ?: return null
        return SharedListItem(
            id = id,
            text = text,
            createdAtEpochMs = createdAt,
            isDone = data["done"] as? Boolean ?: false,
            doneBy = data["doneBy"] as? String,
            doneAtEpochMs = epochMs(data["doneAt"]),
        )
    }

    fun userProfile(id: String, data: Map<String, *>): UserProfile? {
        val phoneNumber = data["phoneNumber"] as? String ?: return null
        val displayName = data["displayName"] as? String ?: return null
        val createdAt = epochMs(data["createdAt"]) ?: return null
        val updatedAt = epochMs(data["updatedAt"]) ?: return null
        return UserProfile(
            uid = data["uid"] as? String ?: id,
            phoneNumber = phoneNumber,
            displayName = displayName,
            avatarColor = data["avatarColor"] as? String ?: AvatarPalette.colors.first(),
            photoURL = data["photoURL"] as? String,
            bubbleTextColor = data["bubbleTextColor"] as? String,
            chatDisplayName = ThreadNames.known(data["chatDisplayName"] as? String),
            fcmTokens = stringMap(data["fcmTokens"]),
            reactionCounts = reactionCounts(data["reactionCounts"]),
            createdAtEpochMs = createdAt,
            updatedAtEpochMs = updatedAt,
        )
    }

    private fun reactionCounts(value: Any?): Map<Tapback, Int> = buildMap {
        (value as? Map<*, *>)?.forEach { (key, count) ->
            val tapback = (key as? String)?.let(Tapback::fromWire) ?: return@forEach
            val times = (count as? Number)?.toInt() ?: return@forEach
            if (times > 0) put(tapback, times)
        }
    }

    fun publicProfile(id: String, data: Map<String, *>): PublicProfile? {
        val displayName = data["displayName"] as? String ?: return null
        return PublicProfile(
            uid = data["uid"] as? String ?: id,
            displayName = displayName,
            avatarColor = data["avatarColor"] as? String ?: AvatarPalette.colors.first(),
            photoURL = data["photoURL"] as? String,
            bubbleTextColor = data["bubbleTextColor"] as? String,
            chatDisplayName = ThreadNames.known(data["chatDisplayName"] as? String),
            updatedAtEpochMs = epochMs(data["updatedAt"]) ?: 0L,
        )
    }

    /** The people in a `searchUsersByName` response. */
    fun directoryPeople(response: Any?): List<DirectoryPerson> =
        ((response as? Map<*, *>)?.get("results") as? List<*>).orEmpty().mapNotNull { item ->
            val person = item as? Map<*, *> ?: return@mapNotNull null
            DirectoryPerson(
                uid = person["uid"] as? String ?: return@mapNotNull null,
                displayName = person["displayName"] as? String ?: return@mapNotNull null,
                avatarColor = person["avatarColor"] as? String ?: AvatarPalette.colors.first(),
                photoURL = person["photoURL"] as? String,
            )
        }

    fun phoneLookup(e164: String, data: Map<String, *>): PhoneLookup? {
        val uid = data["uid"] as? String ?: return null
        val displayName = data["displayName"] as? String ?: return null
        return PhoneLookup(e164, uid, displayName)
    }
}
