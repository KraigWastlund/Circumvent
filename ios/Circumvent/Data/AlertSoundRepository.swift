import Foundation
import FirebaseFirestore
import FirebaseStorage

/// The shared sound catalog, one person's choices, and the sound files on the server.
final class AlertSoundRepository {
    /// Larger than any 30-second sound the app or the catalog makes.
    private static let maxFileBytes: Int64 = 6 * 1024 * 1024

    private var db: Firestore { Firestore.firestore() }
    private var storage: Storage { Storage.storage() }

    /// `isServerCopy` is false for data from the phone's cache, which may be incomplete.
    typealias OnChange<Value> = (_ value: Value, _ isServerCopy: Bool) -> Void

    func listenToCatalog(
        onChange: @escaping OnChange<[AlertSound]>,
        onError: @escaping () -> Void
    ) -> ListenerRegistration {
        db.collection("alertSounds").order(by: "order")
            .addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
                guard let snapshot else { return onError() }
                onChange(
                    snapshot.documents.compactMap { AlertSound(catalogFile: $0.documentID, data: $0.data()) },
                    !snapshot.metadata.isFromCache
                )
            }
    }

    func listenToSettings(
        uid: String,
        onChange: @escaping OnChange<AlertSoundSettings>,
        onError: @escaping () -> Void
    ) -> ListenerRegistration {
        settingsRef(uid).addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
            guard let snapshot else { return onError() }
            let data = snapshot.data(with: .estimate) ?? [:]
            onChange(
                AlertSoundSettings(data: data) { ($0 as? Timestamp)?.dateValue() },
                !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites
            )
        }
    }

    /// nil goes back to the default.
    func setSound(_ choice: String?, for target: AlertSoundTarget, uid: String) async throws {
        try await merge(Self.fields(choice, for: [target]), uid: uid)
    }

    func addCustomSound(_ sound: AlertSound, for target: AlertSoundTarget, uid: String) async throws {
        var fields = Self.fields(sound.fileName, for: [target])
        fields["customSounds"] = [
            sound.fileName: ["name": sound.name, "createdAt": FieldValue.serverTimestamp()] as [String: Any]
        ]
        try await merge(fields, uid: uid)
    }

    func renameCustomSound(_ fileName: String, to name: String, uid: String) async throws {
        try await merge(["customSounds": [fileName: ["name": name]]], uid: uid)
    }

    /// In one write, so nothing is left using a sound that is gone.
    func removeCustomSound(_ fileName: String, usedFor targets: [AlertSoundTarget], uid: String) async throws {
        var fields = Self.fields(nil, for: targets)
        fields["customSounds"] = [fileName: FieldValue.delete()]
        try await merge(fields, uid: uid)
    }

    static func fields(_ choice: String?, for targets: [AlertSoundTarget]) -> [String: Any] {
        let value: Any = choice ?? FieldValue.delete()
        // Only maps with a choice in them: an empty map would replace the stored one.
        return targets.reduce(into: [:]) { set(value, at: $1.path[...], in: &$0) }
    }

    private static func set(_ value: Any, at path: ArraySlice<String>, in fields: inout [String: Any]) {
        guard let key = path.first else { return }
        guard path.count > 1 else {
            fields[key] = value
            return
        }
        var inner = fields[key] as? [String: Any] ?? [:]
        set(value, at: path.dropFirst(), in: &inner)
        fields[key] = inner
    }

    private func merge(_ fields: [String: Any], uid: String) async throws {
        try await settingsRef(uid).setData(
            fields.merging(["updatedAt": FieldValue.serverTimestamp()]) { $1 },
            merge: true
        )
    }

    private func settingsRef(_ uid: String) -> DocumentReference {
        db.collection("alertSoundSettings").document(uid)
    }

    // MARK: Files

    static func path(_ fileName: String, uid: String) -> String {
        AlertSound.isCustom(fileName) ? "customAlertSounds/\(uid)/\(fileName)" : "alertSounds/\(fileName)"
    }

    func download(_ fileName: String, uid: String) async throws -> Data {
        try await storage.reference(withPath: Self.path(fileName, uid: uid)).data(maxSize: Self.maxFileBytes)
    }

    func upload(_ data: Data, fileName: String, uid: String) async throws {
        let metadata = StorageMetadata()
        metadata.contentType = "audio/x-caf"
        _ = try await storage.reference(withPath: Self.path(fileName, uid: uid)).putDataAsync(data, metadata: metadata)
    }

    /// Best effort; deleting the account removes anything left behind.
    func deleteCustomFile(_ fileName: String, uid: String) async {
        guard AlertSound.isCustom(fileName) else { return }
        try? await storage.reference(withPath: Self.path(fileName, uid: uid)).delete()
    }
}
