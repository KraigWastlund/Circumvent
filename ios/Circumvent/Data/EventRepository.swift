import Foundation
import FirebaseFirestore

/// Birthdays and events: `chats/{chatId}/events` for shared ones, `users/{uid}/events` for
/// private ones and those on that person's profile, which the onProfileEventWritten Cloud
/// Function copies to the chats in `sharedWith`. The sendEventReminders Cloud Function sends the
/// reminder due at `remindAt`.
final class EventRepository {
    private var db: Firestore { Firestore.firestore() }

    /// The events of a chat, or `uid`'s private ones without a chat.
    private func collection(chatId: String?, uid: String) -> CollectionReference {
        chatId.map { db.collection("chats").document($0).collection("events") }
            ?? db.collection("users").document(uid).collection("events")
    }

    /// `onChange` gets nil when they can't be loaded.
    func listen(chatId: String?, uid: String, onChange: @escaping ([FamilyEvent]?) -> Void) -> ListenerRegistration {
        collection(chatId: chatId, uid: uid).addSnapshotListener { snapshot, _ in
            onChange(snapshot?.documents.compactMap {
                FamilyEvent(id: $0.documentID, chatId: chatId, data: $0.data())
            })
        }
    }

    func newEventId() -> String {
        db.collection("chats").document().documentID
    }

    func add(_ event: FamilyEvent, uid: String) async throws {
        try await collection(chatId: event.chatId, uid: uid).document(event.id).setData(newFields(event))
    }

    /// Saves changes to `original`, also when it's shared with another chat now.
    func update(_ event: FamilyEvent, replacing original: FamilyEvent, uid: String) async throws {
        let old = collection(chatId: original.chatId, uid: uid).document(original.id)
        guard event.chatId != original.chatId else {
            var fields = Self.fields(event)
            fields["time"] = fields["time"] ?? FieldValue.delete()
            fields["remindAt"] = fields["remindAt"] ?? FieldValue.delete()
            try await old.updateData(fields)
            return
        }
        let batch = db.batch()
        batch.deleteDocument(old)
        batch.setData(newFields(event), forDocument: collection(chatId: event.chatId, uid: uid).document(event.id))
        try await batch.commit()
    }

    func delete(_ event: FamilyEvent, uid: String) async throws {
        try await collection(chatId: event.chatId, uid: uid).document(event.id).delete()
    }

    /// Keeps a birthday on `uid`'s profile under their current name.
    func renameProfileBirthday(uid: String, to name: String) async throws {
        let mine = try await collection(chatId: nil, uid: uid).getDocuments()
        for document in mine.documents {
            guard let event = FamilyEvent(id: document.documentID, chatId: nil, data: document.data()),
                  event.isOwnProfileEntry, event.kind == .birthday, event.title != name else { continue }
            try await document.reference.updateData(["title": name, "updatedAt": FieldValue.serverTimestamp()])
        }
    }

    private func newFields(_ event: FamilyEvent) -> [String: Any] {
        var fields = Self.fields(event)
        fields["createdBy"] = event.createdBy
        fields["createdAt"] = FieldValue.serverTimestamp()
        return fields
    }

    private static func fields(_ event: FamilyEvent) -> [String: Any] {
        var fields: [String: Any] = [
            "kind": event.kind.rawValue,
            "title": event.title,
            "date": event.dateField,
            "timeZone": event.timeZone.identifier,
            "reminder": event.reminder.rawValue,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        fields["time"] = event.timeField
        fields["sharedWith"] = event.sharedWith
        fields["remindAt"] = event.nextReminder(after: Date()).map { Timestamp(date: $0) }
        return fields
    }
}
