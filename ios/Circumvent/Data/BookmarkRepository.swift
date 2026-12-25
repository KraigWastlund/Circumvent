import Foundation
import FirebaseFirestore

/// The signed-in person's bookmarks: `users/{uid}/bookmarks/{messageId}`.
final class BookmarkRepository {
    private func bookmarks(of uid: String) -> CollectionReference {
        Firestore.firestore().collection("users").document(uid).collection("bookmarks")
    }

    /// Newest bookmark first. Errors keep the last list.
    func listenToBookmarks(uid: String, onChange: @escaping ([MessageBookmark]) -> Void) -> ListenerRegistration {
        bookmarks(of: uid)
            .order(by: "createdAt", descending: true)
            .addSnapshotListener { snapshot, error in
                guard let snapshot else {
                    print("Bookmarks couldn't be loaded: \(error?.localizedDescription ?? "unknown error")")
                    return
                }
                onChange(snapshot.documents.compactMap {
                    FirestoreMapper.bookmark(id: $0.documentID, data: $0.data(with: .estimate))
                })
            }
    }

    func setBookmarked(_ bookmarked: Bool, messageId: String, chatId: String, uid: String) async throws {
        let ref = bookmarks(of: uid).document(messageId)
        if bookmarked {
            try await ref.setData(["chatId": chatId, "createdAt": FieldValue.serverTimestamp()])
        } else {
            try await ref.delete()
        }
    }
}
