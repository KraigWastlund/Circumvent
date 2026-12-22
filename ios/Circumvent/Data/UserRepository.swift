import Foundation
import FirebaseFirestore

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
            return "\(PhoneNumberNormalizer.prettyE164(phone)) is not on Chatterific yet."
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

    func lookupPhone(_ e164: String) async throws -> PhoneLookup? {
        let snapshot = try await db.collection("phoneNumbers").document(e164).getDocument()
        guard snapshot.exists, let data = snapshot.data() else { return nil }
        return FirestoreMapper.phoneLookup(e164: e164, data: data)
    }

    func saveProfile(
        uid: String,
        phoneNumber: String,
        displayName: String,
        avatarColor: String,
        existing: UserProfile?
    ) async throws {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(trimmed.count) else {
            throw UserRepositoryError.invalidDisplayName
        }

        let batch = db.batch()
        let userRef = db.collection("users").document(uid)
        let publicRef = db.collection("publicProfiles").document(uid)
        let phoneRef = db.collection("phoneNumbers").document(phoneNumber)
        let now = FieldValue.serverTimestamp()

        if let existing {
            batch.updateData([
                "displayName": trimmed,
                "avatarColor": avatarColor,
                "updatedAt": now
            ], forDocument: userRef)
        } else {
            batch.setData([
                "uid": uid,
                "phoneNumber": phoneNumber,
                "displayName": trimmed,
                "avatarColor": avatarColor,
                "fcmTokens": [String: String](),
                "createdAt": now,
                "updatedAt": now
            ], forDocument: userRef)
        }

        batch.setData([
            "uid": uid,
            "displayName": trimmed,
            "avatarColor": avatarColor,
            "updatedAt": now
        ], forDocument: publicRef)

        batch.setData([
            "uid": uid,
            "displayName": trimmed
        ], forDocument: phoneRef)

        try await batch.commit()
        _ = existing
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
