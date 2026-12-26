import Foundation
import FirebaseFirestore

/// The signed-in person's pinned chats: `users/{uid}/settings/chatList`. Shared with Android.
/// Writes one field at a time, so two devices don't undo each other's changes.
final class PinnedChatsRepository {
    static let chatIdsField = "pinnedChatIds"
    static let columnsField = "pinnedColumns"

    private func document(of uid: String) -> DocumentReference {
        Firestore.firestore().collection("users").document(uid).collection("settings").document("chatList")
    }

    /// Changes made here arrive right away, before they are saved. Errors keep the last pins.
    func listen(uid: String, onChange: @escaping (PinnedChats) -> Void) -> ListenerRegistration {
        document(of: uid).addSnapshotListener { snapshot, error in
            guard let snapshot else {
                print("Pinned chats couldn't be loaded: \(error?.localizedDescription ?? "unknown error")")
                return
            }
            // Offline without a saved copy: not known, rather than nothing pinned.
            if !snapshot.exists && snapshot.metadata.isFromCache { return }
            onChange(FirestoreMapper.pinnedChats(snapshot.data() ?? [:]))
        }
    }

    func setPinned(_ pinned: Bool, chatId: String, uid: String) async throws {
        let change = pinned ? FieldValue.arrayUnion([chatId]) : FieldValue.arrayRemove([chatId])
        try await document(of: uid).setData([Self.chatIdsField: change], merge: true)
    }

    func setOrder(_ chatIds: [String], uid: String) async throws {
        try await document(of: uid).setData([Self.chatIdsField: chatIds], merge: true)
    }

    func setColumns(_ columns: Int, uid: String) async throws {
        try await document(of: uid).setData([Self.columnsField: columns], merge: true)
    }
}
