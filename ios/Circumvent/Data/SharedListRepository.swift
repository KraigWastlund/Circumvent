import Foundation
import FirebaseFirestore

enum SharedListError: LocalizedError {
    case notAllowed

    var errorDescription: String? {
        // Said the same way whoever blocked whom, so nobody is told they were blocked.
        "You can't change lists in this chat right now."
    }
}

/// A chat's shared lists. Any member can change all of them. Except for deleting a list,
/// changes show right away and are sent later when the phone is offline, so callers must not
/// wait for them before letting the person go on.
final class SharedListRepository {
    private var db: Firestore { Firestore.firestore() }

    private func lists(_ chatId: String) -> CollectionReference {
        db.collection("chats").document(chatId).collection("lists")
    }

    private func items(_ chatId: String, _ listId: String) -> CollectionReference {
        lists(chatId).document(listId).collection("items")
    }

    func listenToLists(
        chatId: String,
        onChange: @escaping (SharedListContent<SharedList>) -> Void
    ) -> ListenerRegistration {
        listen(to: lists(chatId), map: SharedList.init(id:data:), sort: SharedList.newestFirst, onChange: onChange)
    }

    func listenToItems(
        chatId: String,
        listId: String,
        onChange: @escaping (SharedListContent<SharedListItem>) -> Void
    ) -> ListenerRegistration {
        listen(
            to: items(chatId, listId),
            map: SharedListItem.init(id:data:),
            sort: SharedListItem.displayOrder,
            onChange: onChange
        )
    }

    private func listen<Element: Equatable>(
        to query: Query,
        map: @escaping (String, [String: Any]) -> Element?,
        sort: @escaping ([Element]) -> [Element],
        onChange: @escaping (SharedListContent<Element>) -> Void
    ) -> ListenerRegistration {
        // Metadata changes too, so an empty offline result is followed by the server's.
        query.addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
            guard let snapshot else {
                onChange(.failed)
                return
            }
            let elements = snapshot.documents.compactMap { map($0.documentID, $0.data(with: .estimate)) }
            onChange(SharedListContent(sort(elements), isFromCache: snapshot.metadata.isFromCache))
        }
    }

    /// Calls `onDeleted` once the server says the list is gone.
    func listenForDeletion(chatId: String, listId: String, onDeleted: @escaping () -> Void) -> ListenerRegistration {
        lists(chatId).document(listId).addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
            guard let snapshot, !snapshot.exists, !snapshot.metadata.isFromCache else { return }
            onDeleted()
        }
    }

    func createList(chatId: String, title: String, uid: String) async throws {
        try await write {
            try await self.lists(chatId).document().setData([
                "title": title,
                "createdBy": uid,
                "createdAt": FieldValue.serverTimestamp()
            ])
        }
    }

    /// Deletes a list and its items. Needs a connection: the items come from the server, so
    /// none that another member added are left behind. The list goes last, so if this fails
    /// partway it can be tried again.
    func deleteList(chatId: String, listId: String) async throws {
        try await write {
            var refs = try await self.items(chatId, listId).getDocuments(source: .server).documents.map(\.reference)
            refs.append(self.lists(chatId).document(listId))
            // A batch holds up to 500 writes.
            for start in stride(from: 0, to: refs.count, by: 400) {
                let batch = self.db.batch()
                refs[start..<min(start + 400, refs.count)].forEach { batch.deleteDocument($0) }
                try await batch.commit()
            }
        }
    }

    func addItem(chatId: String, listId: String, text: String, uid: String) async throws {
        try await write {
            try await self.items(chatId, listId).document().setData([
                "text": text,
                "addedBy": uid,
                "createdAt": FieldValue.serverTimestamp(),
                "done": false
            ])
        }
    }

    func setDone(_ done: Bool, chatId: String, listId: String, itemId: String, uid: String) async throws {
        try await write {
            try await self.items(chatId, listId).document(itemId).updateData([
                "done": done,
                "doneBy": done ? uid : FieldValue.delete(),
                "doneAt": done ? FieldValue.serverTimestamp() : FieldValue.delete()
            ])
        }
    }

    func removeItem(chatId: String, listId: String, itemId: String) async throws {
        try await write { try await self.items(chatId, listId).document(itemId).delete() }
    }

    private func write(_ operation: () async throws -> Void) async throws {
        do {
            try await operation()
        } catch where error.isFirestorePermissionDenied {
            throw SharedListError.notAllowed
        } catch let error as NSError where error.domain == FirestoreErrorDomain
            && error.code == FirestoreErrorCode.notFound.rawValue {
            // Someone else removed the item meanwhile. The listener takes it off the screen.
        }
    }
}
