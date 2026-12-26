import Foundation
import FirebaseFirestore

enum ChatRepositoryError: LocalizedError {
    case noRecipients
    case selfOnly
    case chatMissing
    case chatListUnavailable
    case messagingUnavailable
    case cannotStartChat

    var errorDescription: String? {
        switch self {
        case .noRecipients:
            return "Add at least one family member."
        case .selfOnly:
            return "Choose someone other than yourself."
        case .chatMissing:
            return "That conversation is no longer available."
        case .chatListUnavailable:
            return "Your chats couldn't be loaded."
        // Said the same way whoever blocked whom, so nobody is told they were blocked.
        case .messagingUnavailable:
            return "You can't send messages in this chat right now."
        case .cannotStartChat:
            return "You can't start this chat right now."
        }
    }
}

extension Error {
    /// The Firestore rules refused it.
    var isFirestorePermissionDenied: Bool {
        let error = self as NSError
        return error.domain == FirestoreErrorDomain && error.code == FirestoreErrorCode.permissionDenied.rawValue
    }
}

final class ChatRepository {
    private var db: Firestore { Firestore.firestore() }
    private var keys: ChatKeys { .shared }

    func listenToChats(
        uid: String,
        onChange: @escaping ([Chat]) -> Void,
        onError: @escaping (Error) -> Void = { _ in }
    ) -> ListenerRegistration {
        let query = db.collection("chats")
            .whereField("memberIds", arrayContains: uid)
            .order(by: "updatedAt", descending: true)
        return KeyedListener.listen(onChange: { (snapshot: QuerySnapshot?, error: Error?) in
            // A listener error (missing index, offline, permission) is not
            // "no chats". Firestore stops the listener after an error, so
            // report it and let the session re-attach.
            if let error {
                onError(error)
                return
            }
            guard let snapshot else {
                onError(ChatRepositoryError.chatListUnavailable)
                return
            }
            let chats = snapshot.documents.compactMap { document in
                FirestoreMapper.chat(id: document.documentID, data: document.data(with: .estimate))
            }
            onChange(ChatIdentity.sortedChats(chats))
        }, attach: { query.addSnapshotListener($0) })
    }

    func fetchChats(uid: String) async throws -> [Chat] {
        try await db.collection("chats").whereField("memberIds", arrayContains: uid)
            .getDocuments(source: .server).documents
            .compactMap { FirestoreMapper.chat(id: $0.documentID, data: $0.data(with: .estimate)) }
    }

    func listenToChat(chatId: String, uid: String, onChange: @escaping (ChatAccess) -> Void) -> ListenerRegistration {
        let ref = db.collection("chats").document(chatId)
        return KeyedListener.listen(onChange: { (snapshot: DocumentSnapshot?, error: Error?) in
            let chat = snapshot.flatMap { snapshot in
                snapshot.data(with: .estimate).flatMap { FirestoreMapper.chat(id: snapshot.documentID, data: $0) }
            }
            onChange(ChatAccess.resolve(
                chat: chat,
                uid: uid,
                isFromCache: snapshot?.metadata.isFromCache ?? true,
                error: error
            ))
        }, attach: { ref.addSnapshotListener($0) })
    }

    /// Groups `uid` is invited to and hasn't answered yet.
    func listenToMyInvites(uid: String, onChange: @escaping ([GroupInvite]) -> Void) -> ListenerRegistration {
        listenToInvites(db.collectionGroup("invites").whereField("uid", isEqualTo: uid), onChange: onChange)
    }

    /// People invited to a group who haven't answered yet. Members only.
    func listenToInvites(chatId: String, onChange: @escaping ([GroupInvite]) -> Void) -> ListenerRegistration {
        listenToInvites(db.collection("chats").document(chatId).collection("invites"), onChange: onChange)
    }

    /// The code of the group's join link, or nil while it is off. Members only.
    func listenToJoinLink(chatId: String, onChange: @escaping (String?) -> Void) -> ListenerRegistration {
        db.collection("chats").document(chatId).collection("joinLink").document("current")
            .addSnapshotListener { snapshot, error in
                guard let snapshot else {
                    print("The join link couldn't be loaded: \(error?.localizedDescription ?? "unknown error")")
                    return
                }
                onChange(snapshot.data()?["code"] as? String)
            }
    }

    /// People who asked to join with the group's link, longest waiting first. Members only.
    func listenToJoinRequests(chatId: String, onChange: @escaping ([String]) -> Void) -> ListenerRegistration {
        db.collection("chats").document(chatId).collection("joinRequests").order(by: "createdAt")
            .addSnapshotListener { snapshot, error in
                guard let snapshot else {
                    print("Requests to join couldn't be loaded: \(error?.localizedDescription ?? "unknown error")")
                    return
                }
                onChange(snapshot.documents.map(\.documentID))
            }
    }

    private func listenToInvites(_ query: Query, onChange: @escaping ([GroupInvite]) -> Void) -> ListenerRegistration {
        query.addSnapshotListener { snapshot, error in
            guard let snapshot else {
                print("Group invites couldn't be loaded: \(error?.localizedDescription ?? "unknown error")")
                return
            }
            onChange(GroupInvite.newestFirst(snapshot.documents.compactMap {
                FirestoreMapper.groupInvite(data: $0.data(with: .estimate))
            }))
        }
    }

    /// Listens to one part of a chat's messages. `MessagePager` puts the parts together.
    func listenToMessages(
        chatId: String,
        range: MessageRange,
        onChange: @escaping (MessagePageSnapshot) -> Void
    ) -> ListenerRegistration {
        let query = messagesQuery(chatId: chatId, range: range)
        return KeyedListener.listen(onChange: { (snapshot: QuerySnapshot?, _: Error?) in
            // An error (e.g. no longer a member) is not "no messages": keep what is shown.
            guard let snapshot else { return }
            let messages = snapshot.documents.compactMap { document in
                FirestoreMapper.message(
                    id: document.documentID,
                    chatId: chatId,
                    data: document.data(with: .estimate),
                    isSending: document.metadata.hasPendingWrites
                        && FirestoreMapper.isAwaitingServer(rawData: document.data(with: .none))
                )
            }
            onChange(MessagePageSnapshot(
                messages: messages,
                documentCount: snapshot.documents.count,
                oldest: snapshot.documents.first.flatMap { document in
                    // No estimate: the server hasn't stamped a message that is still being sent.
                    (document.data(with: .none)["createdAt"] as? Timestamp).map {
                        MessageCursor(id: document.documentID, createdAt: $0)
                    }
                },
                isFromCache: snapshot.metadata.isFromCache
            ))
        }, attach: {
            // Metadata changes too: they tell when the server has confirmed the local copy.
            query.addSnapshotListener(includeMetadataChanges: true, listener: $0)
        })
    }

    /// How many of the messages after `start` (nil for all of them) are unread for this person,
    /// looking at no more than the newest `limit`. Reports nil when it failed, which ends it.
    func listenToUnreadCount(
        chatId: String,
        after start: Date?,
        uid: String,
        limit: Int,
        onChange: @escaping (Int?) -> Void
    ) -> ListenerRegistration {
        var query: Query = db.collection("chats").document(chatId).collection("messages").order(by: "createdAt")
        if let start { query = query.whereField("createdAt", isGreaterThan: Timestamp(date: start)) }
        return query.limit(toLast: limit).addSnapshotListener { snapshot, error in
            guard let snapshot else {
                print("Unread messages couldn't be counted: \(error?.localizedDescription ?? "unknown error")")
                onChange(nil)
                return
            }
            onChange(snapshot.documents.filter { document in
                guard let senderId = document.get("senderId") as? String,
                      let type = (document.get("type") as? String).flatMap(MessageType.init) else { return false }
                return ReadReceiptLogic.canBeUnread(senderId: senderId, type: type, currentUid: uid)
            }.count)
        }
    }

    /// Listens to one message, for the quote of an original that isn't loaded with the thread.
    /// Reports nil once the server says it doesn't exist.
    func listenToMessage(
        chatId: String,
        messageId: String,
        onChange: @escaping (Message?) -> Void
    ) -> ListenerRegistration {
        let ref = db.collection("chats").document(chatId).collection("messages").document(messageId)
        return KeyedListener.listen(onChange: { (snapshot: DocumentSnapshot?, _: Error?) in
            guard let snapshot else { return }
            if let data = snapshot.data(with: .estimate) {
                onChange(FirestoreMapper.message(id: messageId, chatId: chatId, data: data))
            } else if !snapshot.metadata.isFromCache {
                onChange(nil)
            }
        }, attach: { ref.addSnapshotListener(includeMetadataChanges: true, listener: $0) })
    }

    /// The chat's pinned messages, newest pin first. Only IDs: the messages are looked up apart.
    func listenToPins(chatId: String, onChange: @escaping ([MessagePin]) -> Void) -> ListenerRegistration {
        db.collection("chats").document(chatId).collection("pins")
            .order(by: "pinnedAt", descending: true)
            .limit(to: MessagePins.maxListed)
            .addSnapshotListener { snapshot, error in
                guard let snapshot else {
                    print("Pinned messages couldn't be loaded: \(error?.localizedDescription ?? "unknown error")")
                    return
                }
                onChange(snapshot.documents.compactMap {
                    FirestoreMapper.pin(id: $0.documentID, data: $0.data(with: .estimate))
                })
            }
    }

    /// Pins or unpins a message for everyone. Leaves the chat's `updatedAt` alone, so the chat
    /// doesn't move up everyone's list.
    func setPinned(_ pinned: Bool, chatId: String, messageId: String, uid: String) async throws {
        let ref = db.collection("chats").document(chatId).collection("pins").document(messageId)
        if pinned {
            try await ref.setData(["pinnedBy": uid, "pinnedAt": FieldValue.serverTimestamp()])
        } else {
            try await ref.delete()
        }
    }

    func messagesQuery(chatId: String, range: MessageRange) -> Query {
        // The ID breaks ties between messages with the same time, so a page can't skip one.
        let ordered = db.collection("chats").document(chatId).collection("messages")
            .order(by: "createdAt")
            .order(by: FieldPath.documentID())
        switch range {
        case .newest(let limit):
            return ordered.limit(toLast: limit)
        case .from(let cursor):
            return ordered.start(at: [cursor.createdAt, cursor.id])
        case .before(let cursor, let limit):
            return ordered.end(before: [cursor.createdAt, cursor.id]).limit(toLast: limit)
        }
    }

    /// Every photo and video message in the chat, in no particular order and including deleted
    /// ones; `ChatAlbum` sorts and filters. Sorting here would need a composite index.
    /// Metadata changes are included so an empty offline result is followed by the server's.
    func listenToMedia(
        chatId: String,
        onChange: @escaping (Result<(messages: [Message], isFromCache: Bool), Error>) -> Void
    ) -> ListenerRegistration {
        db.collection("chats").document(chatId).collection("messages")
            .whereField("type", in: [MessageType.image.rawValue, MessageType.video.rawValue])
            .addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
                guard let snapshot else {
                    onChange(.failure(error ?? ChatRepositoryError.chatMissing))
                    return
                }
                let messages = snapshot.documents.compactMap { document in
                    FirestoreMapper.message(id: document.documentID, chatId: chatId, data: document.data(with: .estimate))
                }
                onChange(.success((messages, snapshot.metadata.isFromCache)))
            }
    }

    /// Opens the 1:1 chat with one person, or creates a group. A new group starts with only
    /// the current user in it; the recipients get an invite and join when they accept.
    func openOrCreateChat(
        currentUid: String,
        recipients: [PhoneLookup],
        groupTitle: String?,
        currentDisplayName: String? = nil
    ) async throws -> Chat {
        // Keep the order people were added so a default group title lists them in that order.
        var seenUids = Set<String>()
        let unique = recipients.filter { recipient in
            recipient.uid != currentUid && seenUids.insert(recipient.uid).inserted
        }
        guard !unique.isEmpty else {
            throw recipients.contains(where: { $0.uid == currentUid }) ? ChatRepositoryError.selfOnly : ChatRepositoryError.noRecipients
        }

        let trimmedTitle = groupTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = !(trimmedTitle?.isEmpty ?? true)
        let isGroup = unique.count > 1 || named

        if !isGroup {
            let memberIds = ChatIdentity.sortedMemberIds([currentUid] + unique.map(\.uid))
            let chatId = ChatIdentity.dmKey(memberIds[0], memberIds[1])
            let ref = db.collection("chats").document(chatId)
            do {
                let existing = try await ref.getDocument()
                if existing.exists, let data = existing.data(), let chat = FirestoreMapper.chat(id: chatId, data: data) {
                    return chat
                }
            } catch where error.isFirestorePermissionDenied {
                // The rules also refuse reading a chat that doesn't exist yet: create it.
            }
            do {
                try await ref.setData([
                    "memberIds": memberIds,
                    "isGroup": false,
                    "dmKey": chatId,
                    "createdBy": currentUid,
                    "createdAt": FieldValue.serverTimestamp(),
                    "updatedAt": FieldValue.serverTimestamp()
                ])
            } catch {
                if let raced = try? await ref.getDocument(), raced.exists,
                   let data = raced.data(), let chat = FirestoreMapper.chat(id: chatId, data: data) {
                    return chat
                }
                throw error.isFirestorePermissionDenied ? ChatRepositoryError.cannotStartChat : error
            }
            // So it's here by the time the first message is written.
            keys.need(chatId)
            let created = try await ref.getDocument()
            guard let data = created.data(), let chat = FirestoreMapper.chat(id: chatId, data: data) else {
                return Chat(
                    id: chatId,
                    memberIds: memberIds,
                    isGroup: false,
                    dmKey: chatId,
                    createdBy: currentUid,
                    createdAt: Date(),
                    updatedAt: Date()
                )
            }
            return chat
        }

        // Groups always get a title: the entered name, or a default built from
        // everyone's display names (creator first).
        let title = ChatIdentity.resolvedGroupTitle(
            entered: trimmedTitle,
            memberNames: [currentDisplayName] + unique.map { Optional($0.displayName) }
        )
        let chatId = try await MemberDirectoryRepository().createGroup(title: title, uids: unique.map(\.uid))
        return Chat(
            id: chatId,
            memberIds: [currentUid],
            isGroup: true,
            title: title,
            createdBy: currentUid,
            createdAt: Date(),
            updatedAt: Date()
        )
    }

    /// Sends a GIF: a text message that says "GIF", with the GIF attached. See `GifMessage`.
    func sendGif(
        _ gif: GifAttachment, chatId: String, senderId: String, replyToId: String? = nil, messageId: String? = nil
    ) async throws {
        try await sendText(
            chatId: chatId, senderId: senderId, text: RichText(GifMessage.fallbackText),
            attachment: [GifMessage.field: GifMessage.fields(for: gif)], isEncrypted: false, replyToId: replyToId,
            messageId: messageId
        )
    }

    /// Sends a poll: a text message that spells it out, with the poll attached. See `PollMessage`.
    func sendPoll(
        _ poll: Poll, chatId: String, senderId: String, replyToId: String? = nil, messageId: String? = nil
    ) async throws {
        await keys.prepare(chatId: chatId)
        let stored = Poll(
            question: try keys.textToStore(poll.question, chatId: chatId),
            options: try poll.options.map { try keys.textToStore($0, chatId: chatId) }
        )
        try await sendText(
            chatId: chatId, senderId: senderId, text: RichText(PollMessage.fallbackText(for: poll)),
            attachment: [PollMessage.field: PollMessage.fields(for: stored)],
            preview: PollMessage.previewText(for: poll), replyToId: replyToId, messageId: messageId
        )
    }

    /// Votes for a choice, or takes the vote back when `option` is nil. Touches only the
    /// user's own entry; the rules refuse anything else.
    func setPollVote(chatId: String, messageId: String, uid: String, option: Int?) async throws {
        let newValue: Any = option ?? FieldValue.delete()
        try await db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(["\(PollMessage.votesField).\(uid)": newValue])
    }

    /// - Parameter mentions: uid -> name for the members mentioned in `text`; see `MessageMentions`.
    /// - Parameter messageId: One from `newMessageId`, for callers that need to find the message again.
    func sendText(
        chatId: String, senderId: String, text: RichText, effect: MessageEffect? = nil, replyToId: String? = nil,
        mentions: [String: String] = [:], messageId: String? = nil
    ) async throws {
        try await sendText(
            chatId: chatId, senderId: senderId, text: text, effect: effect, attachment: nil, replyToId: replyToId, mentions: mentions,
            messageId: messageId
        )
    }

    /// - Parameters:
    ///   - attachment: Fields that make it more than a text message (a GIF or poll).
    ///   - isEncrypted: False for a GIF, whose text the server checks.
    ///   - preview: Chat-list text, when it isn't the message's own text.
    private func sendText(
        chatId: String, senderId: String, text: RichText, effect: MessageEffect? = nil, attachment: [String: Any]?,
        isEncrypted: Bool = true, preview: String? = nil, replyToId: String?, mentions: [String: String] = [:],
        messageId: String? = nil
    ) async throws {
        let message = text.trimmed()
        let trimmed = message.text
        guard !trimmed.isEmpty else { return }
        let chatRef = db.collection("chats").document(chatId)
        let messageRef = chatRef.collection("messages").document(messageId ?? newMessageId(chatId: chatId))
        let preview = MessageCipher.preview(preview ?? trimmed)
        if isEncrypted { await keys.prepare(chatId: chatId) }
        let stored = { (text: String) in
            isEncrypted ? try self.keys.textToStore(text, chatId: chatId) : text
        }
        var fields: [String: Any] = [
            "senderId": senderId,
            "type": MessageType.text.rawValue,
            "text": try stored(trimmed),
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let formatting = MessageFormatting(message)?.wireString {
            fields["formatting"] = formatting
        }
        if let effect { fields[MessageEffect.field] = effect.rawValue }
        if let attachment { fields.merge(attachment) { _, new in new } }
        if let replyToId { fields[MessageReply.field] = replyToId }
        if !mentions.isEmpty { fields[MessageMentions.field] = mentions }
        let batch = db.batch()
        batch.setData(fields, forDocument: messageRef)
        batch.updateData([
            "lastMessageText": try stored(preview),
            "lastMessageSenderId": senderId,
            "lastMessageAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ], forDocument: chatRef)
        try await commitMessage(batch)
    }

    /// Whether the server has a message this device sent earlier, once everything waiting to be
    /// sent has gone out or been refused. Nil when that can't be found out.
    func wasMessageSent(chatId: String, messageId: String) async -> Bool? {
        do {
            try await db.waitForPendingWrites()
            return try await db.collection("chats").document(chatId).collection("messages").document(messageId)
                .getDocument(source: .server).exists
        } catch {
            return error.isFirestorePermissionDenied ? false : nil
        }
    }

    /// Whether the server has this message right now, even while this device still waits to hear
    /// that its write went through. A count is worked out on the server; reading the message
    /// itself would give back the local copy. False when it can't be found out.
    func serverHasMessage(chatId: String, messageId: String) async -> Bool {
        let query = db.collection("chats").document(chatId).collection("messages")
            .whereField(FieldPath.documentID(), isEqualTo: messageId)
        guard let result = try? await query.count.getAggregation(source: .server) else { return false }
        return result.count.intValue > 0
    }

    /// Pre-allocates a message ID so Storage objects and the message share one key.
    func newMessageId(chatId: String) -> String {
        db.collection("chats").document(chatId).collection("messages").document().documentID
    }

    /// Writes an image/video message after its Storage objects are uploaded.
    func sendMedia(_ draft: MediaMessageDraft) async throws {
        let chatRef = db.collection("chats").document(draft.chatId)
        let messageRef = chatRef.collection("messages").document(draft.objectId)
        var fields = draft.messageFields()
        fields["createdAt"] = FieldValue.serverTimestamp()
        let batch = db.batch()
        batch.setData(fields, forDocument: messageRef)
        batch.updateData([
            "lastMessageText": draft.chatPreview,
            "lastMessageSenderId": draft.senderId,
            "lastMessageAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ], forDocument: chatRef)
        try await commitMessage(batch)
    }

    private func commitMessage(_ batch: WriteBatch) async throws {
        do {
            try await batch.commit()
        } catch where error.isFirestorePermissionDenied {
            throw ChatRepositoryError.messagingUnavailable
        }
    }

    /// Not on the chat's own document: every member's chat list listens to that, so each change
    /// there costs a read per member. Only call when `TypingPulse` says there is something to write.
    /// Doesn't wait for the server, so that calls take effect in the order they are made.
    func setTyping(chatId: String, uid: String, isTyping: Bool) {
        let ref = typing(chatId: chatId).document(uid)
        if isTyping {
            ref.setData(["updatedAt": FieldValue.serverTimestamp()])
        } else {
            ref.delete()
        }
    }

    /// When everyone but `uid` last typed. For the open chat only, never the chat list.
    func listenToTyping(
        chatId: String, excluding uid: String, onChange: @escaping ([String: Date]) -> Void
    ) -> ListenerRegistration {
        typing(chatId: chatId).addSnapshotListener { snapshot, error in
            guard let snapshot else {
                print("Typing couldn't be loaded: \(error?.localizedDescription ?? "unknown error")")
                return
            }
            onChange(snapshot.documents.reduce(into: [:]) { typingAt, document in
                guard document.documentID != uid else { return }
                typingAt[document.documentID] = FirestoreMapper.typingAt(document.data(with: .estimate))
            })
        }
    }

    private func typing(chatId: String) -> CollectionReference {
        db.collection("chats").document(chatId).collection("typing")
    }

    /// In an open chat only when there is something to mark; see `ReadMarker`.
    func markRead(chatId: String, uid: String) async throws {
        try await db.collection("chats").document(chatId).updateData([
            "lastReadAt.\(uid)": FieldValue.serverTimestamp()
        ])
    }

    /// `uid` listened to someone else's voice message. The rules accept only the first time.
    func markPlayed(chatId: String, messageId: String, uid: String) async throws {
        try await db.collection("chats").document(chatId).collection("messages").document(messageId).updateData([
            FieldPath(["playedBy", uid]): FieldValue.serverTimestamp()
        ])
    }

    /// Leaves `lastReadAt` alone, so nobody's "Read" goes away. The next `markRead` ends it.
    func markUnread(chatId: String, uid: String) async throws {
        try await db.collection("chats").document(chatId).updateData([
            FieldPath(["markedUnreadAt", uid]): FieldValue.serverTimestamp()
        ])
    }

    /// Takes the chat off this person's list until its next message; nothing is deleted.
    /// `time` is the chat's `timeToHide`.
    func hide(chatId: String, uid: String, time: Date?) async throws {
        try await db.collection("chats").document(chatId).updateData([
            FieldPath(["hiddenAt", uid]): time.map { Timestamp(date: $0) } ?? FieldValue.serverTimestamp()
        ])
    }

    func unhide(chatId: String, uid: String) async throws {
        try await db.collection("chats").document(chatId).updateData([
            FieldPath(["hiddenAt", uid]): FieldValue.delete()
        ])
    }

    func setMuted(chatId: String, uid: String, muted: Bool) async throws {
        try await db.collection("chats").document(chatId).updateData([
            "mutedBy.\(uid)": muted
        ])
    }

    /// Sets the user's own name in this chat, or with nil removes it. Leaves `updatedAt` alone,
    /// like the thread style.
    func setDisplayName(chatId: String, uid: String, name: String?) async throws {
        try await db.collection("chats").document(chatId).updateData([
            FieldPath(["memberDisplayNames", uid]): name ?? FieldValue.delete()
        ])
    }

    /// Sets the thread style for everyone in the chat. Leaves `updatedAt` alone (the rules
    /// require it) so a style change doesn't move the chat up everyone's list.
    func setThreadStyle(chatId: String, style: ThreadStyle) async throws {
        try await db.collection("chats").document(chatId).updateData([
            "threadStyle": style.rawValue
        ])
    }

    /// Uploads `jpeg` and makes it the background for everyone in the chat, with `area` in view
    /// on every screen (nil for the center).
    func setBackground(chatId: String, jpeg: Data, area: BackgroundArea?) async throws {
        let media = MediaRepository()
        let path = ChatBackgroundPaths.newPath(chatId: chatId)
        try await media.upload(data: jpeg, to: path, contentType: "image/jpeg") { _ in }
        // Before the chat points at it, so this device doesn't download it again.
        await ChatBackgroundStore.shared.store(jpeg, path: path, chatId: chatId)
        do {
            try await replaceBackground(chatId: chatId, with: path, area: area)
        } catch {
            await media.deleteIfPresent(path: path)
            throw error
        }
    }

    func removeBackground(chatId: String) async throws {
        try await replaceBackground(chatId: chatId, with: nil, area: nil)
    }

    /// Changes the chat's background and deletes the image it replaced (best effort). A
    /// transaction, so when two members change it at once each deletes a different old image
    /// and none is left behind. Like the thread style, it leaves `updatedAt` alone.
    private func replaceBackground(chatId: String, with path: String?, area: BackgroundArea?) async throws {
        let ref = db.collection("chats").document(chatId)
        var fields: [String: Any] = ["backgroundPath": FieldValue.delete(), "backgroundArea": FieldValue.delete()]
        if let path {
            fields["backgroundPath"] = path
            if let area { fields["backgroundArea"] = area.wire(path: path) }
        }
        let newFields = fields
        let previous = try await db.runTransaction { transaction, errorPointer -> Any? in
            do {
                let snapshot = try transaction.getDocument(ref)
                transaction.updateData(newFields, forDocument: ref)
                return snapshot.data()?["backgroundPath"]
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
        if let previous = ChatBackgroundPaths.validated(previous, chatId: chatId), previous != path {
            await MediaRepository().deleteIfPresent(path: previous)
        }
    }

    func setReaction(chatId: String, messageId: String, uid: String, tapback: Tapback?) async throws {
        let messageRef = db.collection("chats").document(chatId).collection("messages").document(messageId)
        if let tapback {
            try await messageRef.updateData(["reactions.\(uid)": tapback.rawValue])
        } else {
            try await messageRef.updateData(["reactions.\(uid)": FieldValue.delete()])
        }
    }

    /// Replaces the text, formatting and effect of the sender's own message and stamps `editedAt`; when it was the
    /// chat's latest message, the same batch replaces the chat-list preview. Every member's
    /// snapshot listener picks up the change. No push is sent (pushes are for new messages).
    func editText(_ message: Message, uid: String, newText: RichText, effect: MessageEffect?, chatPreview: String?) async throws {
        guard MessageEditing.canEdit(message, currentUid: uid) else { return }
        let chatRef = db.collection("chats").document(message.chatId)
        await keys.prepare(chatId: message.chatId)
        var fields: [String: Any] = [
            "text": try keys.textToStore(newText.text, chatId: message.chatId),
            "editedAt": FieldValue.serverTimestamp()
        ]
        if let formatting = MessageFormatting(newText)?.wireString {
            fields["formatting"] = formatting
        } else if message.formatting != nil {
            fields["formatting"] = FieldValue.delete()
        }
        if let effect {
            fields[MessageEffect.field] = effect.rawValue
        } else if message.effect != nil {
            fields[MessageEffect.field] = FieldValue.delete()
        }
        let batch = db.batch()
        batch.updateData(fields, forDocument: chatRef.collection("messages").document(message.id))
        if let chatPreview {
            batch.updateData([
                "lastMessageText": try keys.textToStore(MessageCipher.preview(chatPreview), chatId: message.chatId),
                "updatedAt": FieldValue.serverTimestamp()
            ], forDocument: chatRef)
        }
        try await batch.commit()
    }

    /// Deletes `message` for everyone: one batch turns the document into a tombstone
    /// (content cleared, `deleted`/`deletedAt`/`deletedBy` set), removes its pin and, when it
    /// was the chat's latest message, replaces the chat-list preview. Then removes its Storage
    /// objects (best effort; Storage rules already deny reads of a deleted message's media).
    /// Every member's snapshot listener picks up the tombstone.
    func deleteForEveryone(_ message: Message, uid: String, chatPreview: String?) async throws {
        guard MessageDeletion.canDelete(message, currentUid: uid) else { return }
        let chatRef = db.collection("chats").document(message.chatId)
        let messageRef = chatRef.collection("messages").document(message.id)
        var fields: [String: Any] = [
            "deleted": true,
            "deletedAt": FieldValue.serverTimestamp(),
            "deletedBy": uid
        ]
        for field in MessageDeletion.clearedFields {
            fields[field] = FieldValue.delete()
        }
        func commit(preview: String?) async throws {
            let batch = db.batch()
            batch.updateData(fields, forDocument: messageRef)
            // Always: someone may have pinned it a moment ago. No pin is fine too.
            batch.deleteDocument(chatRef.collection("pins").document(message.id))
            if let preview {
                batch.updateData([
                    "lastMessageText": preview,
                    "updatedAt": FieldValue.serverTimestamp()
                ], forDocument: chatRef)
            }
            try await batch.commit()
        }
        do {
            try await commit(preview: chatPreview)
        } catch where error.isFirestorePermissionDenied && chatPreview != nil {
            // In a 1:1 chat where someone is blocked, the rules allow only this fixed preview.
            try await commit(preview: MessageDeletion.deletedLabel)
        }
        if message.type == .audio {
            VoiceAudioCache.remove(chatId: message.chatId, messageId: message.id)
        }

        let storagePaths = MessageDeletion.storagePathsToDelete(for: message)
        guard !storagePaths.isEmpty else { return }
        let media = MediaRepository()
        for path in storagePaths {
            await media.deleteIfPresent(path: path)
            await MediaImageCache.shared.remove(path)
        }
    }

    /// Renames a group. A blank `title` falls back to the default title built from
    /// `memberNames`. Returns the title that was saved.
    @discardableResult
    func renameGroup(chatId: String, title: String, memberNames: [String?]) async throws -> String {
        let resolved = ChatIdentity.resolvedGroupTitle(entered: title, memberNames: memberNames)
        try await db.collection("chats").document(chatId).updateData([
            "title": resolved,
            "updatedAt": FieldValue.serverTimestamp()
        ])
        return resolved
    }

    /// Removes someone else from a group. The rules allow it only for the group's creator.
    /// A transaction, so a member who joined or left meanwhile isn't undone; does nothing if
    /// the person is already gone.
    func removeMember(chatId: String, uid: String) async throws {
        let ref = db.collection("chats").document(chatId)
        _ = try await db.runTransaction { transaction, errorPointer -> Any? in
            do {
                let snapshot = try transaction.getDocument(ref)
                guard let memberIds = snapshot.data()?["memberIds"] as? [String],
                      memberIds.contains(uid) else { return nil }
                transaction.updateData([
                    "memberIds": FieldValue.arrayRemove([uid]),
                    // Phone numbers stored by older app versions.
                    "memberPhones.\(uid)": FieldValue.delete(),
                    "updatedAt": FieldValue.serverTimestamp()
                ], forDocument: ref)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }

    /// A transaction, so it only succeeds once the server has it. Offline it fails instead of
    /// waiting forever, and nothing on this device looks like you left until you have.
    func leaveGroup(chatId: String, uid: String) async throws {
        let ref = db.collection("chats").document(chatId)
        _ = try await db.runTransaction { transaction, _ -> Any? in
            transaction.updateData([
                "memberIds": FieldValue.arrayRemove([uid]),
                // Phone numbers stored by older app versions.
                "memberPhones.\(uid)": FieldValue.delete(),
                "updatedAt": FieldValue.serverTimestamp()
            ], forDocument: ref)
            return nil
        }
    }
}

/// What a chat listener update says about the current user's access to the chat.
enum ChatAccess: Equatable {
    case available(Chat)
    /// Not a member any more, or the chat is gone.
    case lost
    /// Nothing certain yet (offline, a passing error, only an old local copy).
    case unknown

    static func resolve(chat: Chat?, uid: String, isFromCache: Bool, error: Error?) -> ChatAccess {
        if let error { return error.isFirestorePermissionDenied ? .lost : .unknown }
        guard let chat else { return .unknown }
        if chat.memberIds.contains(uid) { return .available(chat) }
        // The local copy can be from before the user was added back.
        return isFromCache ? .unknown : .lost
    }

    /// Error line for a message that didn't send, without Firestore's raw "permissions" text.
    static func sendErrorText(_ error: Error, what: String) -> String {
        error.isFirestorePermissionDenied
            ? "Couldn't send \(what). You may no longer be in this chat."
            : "Couldn't send \(what). \(error.localizedDescription)"
    }
}

// MARK: - Search

extension ChatRepository: MessageSearchSource {
    private static let searchPageSize = 500

    func searchPage(chatId: String) async throws -> MessageSearchPage {
        try await searchPage(chatId: chatId, after: nil)
    }

    private func searchPage(chatId: String, after last: DocumentSnapshot?) async throws -> MessageSearchPage {
        var query = db.collection("chats").document(chatId).collection("messages")
            .order(by: "createdAt", descending: true)
            .limit(to: Self.searchPageSize)
        if let last { query = query.start(afterDocument: last) }
        let snapshot: QuerySnapshot
        do {
            snapshot = try await query.getDocuments(source: .server)
            if isWaitingForKey(snapshot, chatId: chatId) {
                await keys.waitForKey(chatId)
                // Never save words that couldn't be read as if there were none.
                if isWaitingForKey(snapshot, chatId: chatId) { throw MessageSearchError.notReadable }
            }
        } catch let error as NSError where error.domain == FirestoreErrorDomain
            && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            throw MessageSearchError.notAllowed
        }
        // Without what this device hasn't sent yet: its times are the device's, not the server's.
        // The change listeners bring it once it's accepted.
        var page = MessageSearchPage(messages: messages(in: snapshot, chatId: chatId, includingPending: false))
        if snapshot.documents.count == Self.searchPageSize, let last = snapshot.documents.last {
            page.next = { try await self.searchPage(chatId: chatId, after: last) }
        }
        return page
    }

    func messagesOnDevice(chatId: String) async -> [Message] {
        let query = db.collection("chats").document(chatId).collection("messages")
        guard let snapshot = try? await query.getDocuments(source: .cache),
              !isWaitingForKey(snapshot, chatId: chatId) else { return [] }
        return messages(in: snapshot, chatId: chatId)
    }

    func listenToChanges(
        chatId: String,
        change: MessageChange,
        from date: Date,
        onChange: @escaping (Result<MessageChangeSnapshot, Error>) -> Void
    ) -> () -> Void {
        let query = db.collection("chats").document(chatId).collection("messages")
            .whereField(change.field, isGreaterThanOrEqualTo: Timestamp(date: date))
        let listener = KeyedListener.listen(onChange: { (snapshot: QuerySnapshot?, error: Error?) in
            guard let snapshot else {
                onChange(.failure(error ?? ChatRepositoryError.chatMissing))
                return
            }
            if self.isWaitingForKey(snapshot, chatId: chatId) {
                // Comes again with the key.
                self.keys.need(chatId)
                return
            }
            onChange(.success(MessageChangeSnapshot(
                messages: self.messages(in: snapshot, chatId: chatId),
                pendingIds: Set(snapshot.documents.filter(\.metadata.hasPendingWrites).map(\.documentID)),
                isFromCache: snapshot.metadata.isFromCache
            )))
        }, attach: {
            // Metadata changes too: they tell when the server has confirmed the local copy.
            query.addSnapshotListener(includeMetadataChanges: true, listener: $0)
        })
        return { listener.remove() }
    }

    private func isWaitingForKey(_ snapshot: QuerySnapshot, chatId: String) -> Bool {
        snapshot.documents.contains { keys.isWaitingForKey($0.get("text"), chatId: chatId) }
    }

    private func messages(in snapshot: QuerySnapshot, chatId: String, includingPending: Bool = true) -> [Message] {
        snapshot.documents.compactMap { document in
            guard includingPending || !document.metadata.hasPendingWrites else { return nil }
            return FirestoreMapper.message(id: document.documentID, chatId: chatId, data: document.data(with: .estimate))
        }
    }
}

// MARK: - On This Day

extension ChatRepository: OnThisDaySource {
    /// Reads all of that day's messages, not only photos: a filter on `type` as well would
    /// need a composite index, and a day is few messages.
    func listenToMessages(
        in window: OnThisDay.Window,
        onChange: @escaping (Result<(messages: [Message], isFromCache: Bool), Error>) -> Void
    ) -> () -> Void {
        // Metadata changes too: they tell when the server has confirmed the local copy.
        let listener = db.collection("chats").document(window.chatId).collection("messages")
            .whereField("createdAt", isGreaterThanOrEqualTo: Timestamp(date: window.day.start))
            .whereField("createdAt", isLessThan: Timestamp(date: window.day.end))
            .addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
                guard let snapshot else {
                    onChange(.failure(error ?? ChatRepositoryError.chatMissing))
                    return
                }
                onChange(.success((
                    self.messages(in: snapshot, chatId: window.chatId), snapshot.metadata.isFromCache
                )))
            }
        return { listener.remove() }
    }
}
