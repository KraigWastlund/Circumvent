import Foundation
import FirebaseFirestore
import FirebaseFunctions
import FirebaseStorage

enum UserRepositoryError: LocalizedError {
    case missingPhoneNumber
    case invalidDisplayName
    case notRegistered(String)

    var errorDescription: String? {
        switch self {
        case .missingPhoneNumber:
            return "Your account is missing a verified phone number."
        case .invalidDisplayName:
            return "Enter a name between 1 and 40 characters."
        case .notRegistered(let phone):
            return "\(PhoneNumberNormalizer.prettyE164(phone)) is not on Yak Yak yet."
        }
    }
}

final class UserRepository {
    private var db: Firestore { Firestore.firestore() }

    func fetchProfile(uid: String) async throws -> UserProfile? {
        let snapshot = try await db.collection("users").document(uid).getDocument()
        guard snapshot.exists, let data = snapshot.data(with: .estimate) else { return nil }
        return FirestoreMapper.userProfile(id: uid, data: data)
    }

    func listenToProfile(
        uid: String,
        onChange: @escaping (UserProfile?) -> Void,
        onUnresolved: @escaping () -> Void = {}
    ) -> ListenerRegistration {
        db.collection("users").document(uid).addSnapshotListener { snapshot, error in
            // A listener error (offline, permission) is not "no profile". Reporting
            // nil here would send a signed-in user back to profile setup. Still
            // tell the session so a fresh launch doesn't sit on "Loading…" forever.
            if error != nil {
                onUnresolved()
                return
            }
            guard let snapshot else {
                onUnresolved()
                return
            }
            guard snapshot.exists else {
                onChange(nil)
                return
            }
            // Right after a local write that uses serverTimestamp() (saving the
            // profile, or storing the push token), the pending snapshot has NSNull
            // for createdAt/updatedAt. The default .none behavior would make the
            // mapper return nil and look like the profile does not exist.
            guard let data = snapshot.data(with: .estimate),
                  let profile = FirestoreMapper.userProfile(id: uid, data: data) else {
                // The document exists but couldn't be decoded: not "no profile" either.
                onUnresolved()
                return
            }
            onChange(profile)
        }
    }

    func fetchPublicProfile(uid: String) async throws -> PublicProfile? {
        let snapshot = try await db.collection("publicProfiles").document(uid).getDocument()
        guard snapshot.exists, let data = snapshot.data(with: .estimate) else { return nil }
        return FirestoreMapper.publicProfile(id: uid, data: data)
    }

    /// Live public card so name/color/photo changes show up without a relaunch.
    /// Errors and undecodable documents are ignored (keep the last value). A card the server
    /// says is gone means the account was deleted.
    func listenToPublicProfile(
        uid: String,
        onChange: @escaping (PublicProfile) -> Void
    ) -> ListenerRegistration {
        db.collection("publicProfiles").document(uid).addSnapshotListener { snapshot, error in
            guard error == nil, let snapshot else { return }
            guard snapshot.exists else {
                // Missing from the cache only means it hasn't been loaded yet.
                if !snapshot.metadata.isFromCache { onChange(.deletedAccount(uid: uid)) }
                return
            }
            guard let data = snapshot.data(with: .estimate),
                  let profile = FirestoreMapper.publicProfile(id: uid, data: data) else { return }
            onChange(profile)
        }
    }

    func lookupPhone(_ e164: String) async throws -> PhoneLookup? {
        let snapshot = try await db.collection("phoneNumbers").document(e164).getDocument()
        guard snapshot.exists, let data = snapshot.data() else { return nil }
        return FirestoreMapper.phoneLookup(e164: e164, data: data)
    }

    func saveProfile(
        uid: String,
        phoneNumber: String,
        displayName: String,
        chatDisplayName: String?,
        avatarColor: String,
        bubbleTextColor: String?,
        existing: UserProfile?,
        initialPhotoURL: String? = nil
    ) async throws {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(trimmed.count) else {
            throw UserRepositoryError.invalidDisplayName
        }

        let chatDisplayName = ChatDisplayName.clean(chatDisplayName).map(ChatDisplayName.limited)

        let batch = db.batch()
        let userRef = db.collection("users").document(uid)
        let publicRef = db.collection("publicProfiles").document(uid)
        let phoneRef = db.collection("phoneNumbers").document(phoneNumber)
        let now = FieldValue.serverTimestamp()

        if existing != nil {
            batch.updateData([
                "displayName": trimmed,
                "chatDisplayName": chatDisplayName ?? FieldValue.delete(),
                "avatarColor": avatarColor,
                "bubbleTextColor": bubbleTextColor ?? FieldValue.delete(),
                "updatedAt": now
            ], forDocument: userRef)
        } else {
            var userData: [String: Any] = [
                "uid": uid,
                "phoneNumber": phoneNumber,
                "displayName": trimmed,
                "avatarColor": avatarColor,
                "fcmTokens": [String: String](),
                "createdAt": now,
                "updatedAt": now
            ]
            if let chatDisplayName {
                userData["chatDisplayName"] = chatDisplayName
            }
            if let bubbleTextColor {
                userData["bubbleTextColor"] = bubbleTextColor
            }
            if let initialPhotoURL {
                userData["photoURL"] = initialPhotoURL
            }
            batch.setData(userData, forDocument: userRef)
        }

        // users/{uid} is the source of truth for photoURL. Carry it into the public
        // card explicitly so saving a new name/color never wipes the photo, and so
        // a removed photo doesn't linger on the public card either.
        var publicData: [String: Any] = [
            "uid": uid,
            "displayName": trimmed,
            "avatarColor": avatarColor,
            "updatedAt": now
        ]
        if let chatDisplayName {
            publicData["chatDisplayName"] = chatDisplayName
        }
        if let bubbleTextColor {
            publicData["bubbleTextColor"] = bubbleTextColor
        }
        if let photoURL = existing?.photoURL ?? initialPhotoURL {
            publicData["photoURL"] = photoURL
        }
        batch.setData(publicData, forDocument: publicRef)

        batch.setData([
            "uid": uid,
            "displayName": trimmed
        ], forDocument: phoneRef)

        try await batch.commit()
    }

    /// Counts a reaction this person added, for the order of their quick reactions.
    func countReaction(_ tapback: Tapback, uid: String) async throws {
        try await db.collection("users").document(uid).updateData([
            FieldPath(["reactionCounts", tapback.rawValue]): FieldValue.increment(Int64(1)),
            FieldPath(["updatedAt"]): FieldValue.serverTimestamp()
        ])
    }

    // MARK: - Deleting the account

    private struct DeleteAccountResponse: Decodable, Sendable {
        let deleted: Bool
    }

    /// Deletes the signed-in person's account on the server. Safe to call again after a
    /// failure, or when it's unknown whether an earlier call worked.
    func deleteMyAccount() async throws {
        var callable = Functions.functions().httpsCallable(
            "deleteMyAccount",
            requestAs: [String: String].self,
            responseAs: DeleteAccountResponse.self
        )
        callable.timeoutInterval = 120
        _ = try await callable.call([:])
    }

    static func deletionFailure(for error: Error) -> AccountDeletion.Failure {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain { return .connection }
        guard nsError.domain == FunctionsErrorDomain else { return .other }
        switch FunctionsErrorCode(rawValue: nsError.code) {
        case .unavailable, .deadlineExceeded: return .connection
        case .unauthenticated: return .signedOut
        case .notFound: return .notAvailable // The function isn't deployed.
        default: return .other
        }
    }

    /// Whether the server already deleted this account's profile. False when that can't be
    /// checked.
    func isAccountDeleted(uid: String) async -> Bool {
        let snapshot = try? await db.collection("deletedAccounts").document(uid).getDocument()
        return snapshot?.exists == true
    }

    // MARK: - Profile photo

    private var storage: Storage { Storage.storage() }

    static func profilePhotoPath(uid: String, objectId: String) -> String {
        "profilePhotos/\(uid)/\(objectId).jpg"
    }

    /// Uploads an already-processed JPEG to `profilePhotos/{uid}/{uuid}.jpg` and
    /// returns its download URL. A fresh object name per upload means the URL
    /// changes, so other devices' in-memory avatar caches pick up the new photo.
    func uploadProfilePhoto(uid: String, jpeg: Data) async throws -> String {
        let path = Self.profilePhotoPath(uid: uid, objectId: UUID().uuidString.lowercased())
        let ref = storage.reference(withPath: path)
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        metadata.cacheControl = "public, max-age=31536000"
        do {
            _ = try await ref.putDataAsync(jpeg, metadata: metadata)
            return try await ref.downloadURL().absoluteString
        } catch {
            throw MediaError.uploadFailed(Self.photoUploadMessage(for: error))
        }
    }

    private static func photoUploadMessage(for error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == StorageErrorDomain,
           let code = StorageErrorCode(rawValue: nsError.code),
           code == .unauthorized || code == .unauthenticated {
            return "You don't have permission to upload this profile photo."
        }
        return MediaRepository.message(for: error)
    }

    /// Sets (or with nil, removes) photoURL on users/{uid} and publicProfiles/{uid}
    /// in one batch. Only called from explicit user actions, never from listeners.
    func setPhotoURL(uid: String, photoURL: String?) async throws {
        let batch = db.batch()
        let value: Any = photoURL ?? FieldValue.delete()
        let now = FieldValue.serverTimestamp()
        batch.updateData([
            "photoURL": value,
            "updatedAt": now
        ], forDocument: db.collection("users").document(uid))
        batch.updateData([
            "photoURL": value,
            "updatedAt": now
        ], forDocument: db.collection("publicProfiles").document(uid))
        try await batch.commit()
    }

    /// Best-effort cleanup of a previous photo. Only deletes objects inside the
    /// caller's own profilePhotos folder.
    func deleteProfilePhoto(uid: String, downloadURL: String) async {
        // Not Storage.reference(forURL:): it fatalErrors on unexpected URLs/buckets.
        guard let path = Self.storagePath(fromDownloadURL: downloadURL),
              path.hasPrefix("profilePhotos/\(uid)/"),
              !path.contains("..") else { return }
        try? await storage.reference(withPath: path).delete()
    }

    /// Object path from a Firebase download URL
    /// (`https://firebasestorage.googleapis.com/v0/b/{bucket}/o/{encoded path}?…`).
    static func storagePath(fromDownloadURL url: String) -> String? {
        guard let components = URLComponents(string: url), components.scheme == "https" else { return nil }
        let parts = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true)
        guard let objectIndex = parts.firstIndex(of: "o"),
              objectIndex > 0, parts[objectIndex - 1] != "b",
              objectIndex + 1 < parts.count else { return nil }
        let encoded = parts[(objectIndex + 1)...].joined(separator: "/")
        return encoded.removingPercentEncoding
    }

    func saveFcmToken(uid: String, deviceId: String, token: String) async throws {
        try await db.collection("users").document(uid).updateData([
            "fcmTokens.\(deviceId)": token,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    func removeFcmToken(uid: String, deviceId: String) async throws {
        try await db.collection("users").document(uid).updateData([
            "fcmTokens.\(deviceId)": FieldValue.delete(),
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }
}
