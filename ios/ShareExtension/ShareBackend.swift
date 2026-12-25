import FirebaseCore
import FirebaseFirestore
import FirebaseStorage
import Foundation

enum ShareError: LocalizedError {
    case messagingUnavailable

    var errorDescription: String? {
        switch self {
        // Same words as the app, so nobody is told they were blocked.
        case .messagingUnavailable: return "You can't send messages in this chat right now."
        }
    }
}

/// The extension's Firebase access: the signed-in user's chats, and sending to one of them.
/// Kept apart from the app's `ChatRepository`, which brings along most of the app. The messages
/// it writes must stay the same as `ChatRepository.sendText` and `sendMedia`.
@MainActor
final class ShareBackend {
    private static var needsFirestoreSettings = true
    private let media = MediaRepository()
    private var isCommitting = false

    private var db: Firestore {
        let db = Firestore.firestore()
        if Self.needsFirestoreSettings {
            Self.needsFirestoreSettings = false
            let settings = FirestoreSettings()
            // Nothing is kept: a message must not go out later, after the sheet is gone.
            settings.cacheSettings = MemoryCacheSettings()
            db.settings = settings
        }
        return db
    }

    /// The uid of the person signed in to the app, or nil.
    func connect() -> String? {
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        Storage.storage().maxUploadRetryTime = 60
        return SharedSignIn.signedInUserId()
    }

    /// Newest first, like the chat list, with the public cards of everyone in them.
    func loadChats(uid: String) async throws -> (chats: [Chat], profiles: [String: PublicProfile]) {
        let snapshot = try await db.collection("chats")
            .whereField("memberIds", arrayContains: uid)
            .order(by: "updatedAt", descending: true)
            .getDocuments(source: .server)
        let chats = ChatIdentity.sortedChats(snapshot.documents.compactMap(Self.chat))
        return (chats, await profiles(of: Set(chats.flatMap(\.memberIds))))
    }

    /// Someone whose card can't be loaded is left out; their chat still shows.
    private func profiles(of uids: Set<String>) async -> [String: PublicProfile] {
        let cards = db.collection("publicProfiles")
        return await withTaskGroup(of: PublicProfile?.self) { group in
            for uid in uids {
                group.addTask {
                    guard let data = try? await cards.document(uid).getDocument().data() else { return nil }
                    return Self.profile(uid: uid, data: data)
                }
            }
            var result: [String: PublicProfile] = [:]
            for await profile in group {
                if let profile { result[profile.uid] = profile }
            }
            return result
        }
    }

    func newMessageId(chatId: String) -> String {
        db.collection("chats").document(chatId).collection("messages").document().documentID
    }

    func upload(
        _ payload: SharedMedia.Payload,
        messageId: String,
        chatId: String,
        uid: String,
        progress: @escaping (Double) -> Void
    ) async throws -> MediaMessageDraft {
        let report: (Double, Double) -> Void = { progress(UploadProgress.combined(thumbnail: $0, main: $1)) }
        switch payload {
        case .image(let image):
            return try await media.upload(image, objectId: messageId, chatId: chatId, senderId: uid, progress: report)
        case .video(let video):
            return try await media.upload(video, objectId: messageId, chatId: chatId, senderId: uid, progress: report)
        }
    }

    func send(_ draft: MediaMessageDraft) async throws {
        try await write(
            draft.messageFields(), id: draft.objectId, preview: draft.chatPreview,
            chatId: draft.chatId, uid: draft.senderId
        )
    }

    func send(text: String, chatId: String, uid: String) async throws {
        // From the app. Without them the text goes out plain and the server encrypts it.
        let keyring = (try? ChatKeyStore.keychain.load()).flatMap { $0.uid == uid ? $0 : nil }
        let stored = { (text: String) in try keyring?.textToStore(text, chatId: chatId) ?? text }
        try await write(
            ["senderId": uid, "type": MessageType.text.rawValue, "text": try stored(text)],
            id: newMessageId(chatId: chatId), preview: try stored(MessageCipher.preview(text)), chatId: chatId, uid: uid
        )
    }

    private func write(_ fields: [String: Any], id: String, preview: String, chatId: String, uid: String) async throws {
        var fields = fields
        fields["createdAt"] = FieldValue.serverTimestamp()
        let chat = db.collection("chats").document(chatId)
        let batch = db.batch()
        batch.setData(fields, forDocument: chat.collection("messages").document(id))
        batch.updateData([
            "lastMessageText": preview,
            "lastMessageSenderId": uid,
            "lastMessageAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ], forDocument: chat)
        isCommitting = true
        defer { isCommitting = false }
        do {
            try await batch.commit()
        } catch let error as NSError where error.domain == FirestoreErrorDomain
            && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            throw ShareError.messagingUnavailable
        }
    }

    /// Drops a message that is still waiting for a connection, so it can't go out after Cancel.
    func cancelPendingWrite() {
        guard isCommitting else { return }
        db.terminate { _ in }
        Self.needsFirestoreSettings = true
    }

    /// Only what the picker shows; the app's mapper knows the rest.
    private static func chat(_ document: QueryDocumentSnapshot) -> Chat? {
        let data = document.data(with: .estimate)
        guard let memberIds = data["memberIds"] as? [String],
              let createdBy = data["createdBy"] as? String,
              let createdAt = (data["createdAt"] as? Timestamp)?.dateValue(),
              let updatedAt = (data["updatedAt"] as? Timestamp)?.dateValue() else { return nil }
        let title = data["title"] as? String
        return Chat(
            id: document.documentID,
            memberIds: memberIds,
            isGroup: data["isGroup"] as? Bool ?? (memberIds.count > 2 || title?.isEmpty == false),
            title: title,
            createdBy: createdBy,
            createdAt: createdAt,
            updatedAt: updatedAt,
            memberDisplayNames: (data["memberDisplayNames"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        )
    }

    private nonisolated static func profile(uid: String, data: [String: Any]) -> PublicProfile? {
        guard let name = data["displayName"] as? String else { return nil }
        return PublicProfile(
            uid: uid,
            displayName: name,
            chatDisplayName: data["chatDisplayName"] as? String,
            avatarColor: data["avatarColor"] as? String ?? AvatarPalette.colors[0],
            photoURL: data["photoURL"] as? String,
            updatedAt: Date()
        )
    }
}
