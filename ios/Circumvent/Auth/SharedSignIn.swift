import Foundation
import FirebaseAuth
import Security

/// Shares the app's sign-in with the share extension: Firebase Auth keeps the signed-in user in
/// a keychain group that both can read, instead of in the app's own.
enum SharedSignIn {
    /// `KeychainAccessGroup` in Info.plist, with the team ID in front.
    static var accessGroup: String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KeychainAccessGroup") as? String,
              !group.isEmpty else { return nil }
        return group
    }

    /// App: moves the sign-in to the shared group, once. Someone who signed in with an older
    /// version stays signed in. If anything goes wrong the sign-in stays where it was and only
    /// the share extension goes without it; the next launch tries again.
    static func moveToSharedGroup(_ auth: Auth = Auth.auth()) {
        // Also waits until Firebase has read its saved state.
        let user = auth.currentUser
        guard let group = accessGroup, auth.userAccessGroup != group, canStore(in: group) else { return }
        if user == nil {
            // Switching groups erases the old copy, so make sure nobody is signed in there.
            // It can look that way when the keychain was locked as the app started.
            do {
                guard try auth.getStoredUser(forAccessGroup: nil) == nil else { return }
            } catch {
                return
            }
        }
        do {
            try auth.useUserAccessGroup(group)
            guard let user else { return }
            save(user, in: auth)
            if try auth.getStoredUser(forAccessGroup: group)?.uid == user.uid { return }
        } catch {
            print("Sign-in couldn't be shared with the share extension: \(error.localizedDescription)")
        }
        try? auth.useUserAccessGroup(nil)
        if let user { save(user, in: auth) }
    }

    /// Share extension: the uid of whoever is signed in to the app, read again each time.
    static func signedInUserId(_ auth: Auth = Auth.auth()) -> String? {
        guard let group = accessGroup else { return nil }
        do {
            try auth.useUserAccessGroup(group)
        } catch {
            return nil
        }
        return auth.currentUser?.uid
    }

    private static func save(_ user: User, in auth: Auth) {
        auth.updateCurrentUser(user, completion: nil)
        // The update runs on Firebase's own queue. Reading the user waits for it.
        _ = auth.currentUser
    }

    /// False without the entitlement (unsigned builds) and before the first unlock after a restart.
    private static func canStore(in group: String) -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "SharedSignIn",
            kSecAttrAccount as String: "check",
            kSecAttrAccessGroup as String: group,
            kSecUseDataProtectionKeychain as String: true
        ]
        SecItemDelete(query as CFDictionary)
        query[kSecValueData as String] = Data([0])
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { return false }
        query[kSecValueData as String] = nil
        query[kSecAttrAccessible as String] = nil
        SecItemDelete(query as CFDictionary)
        return true
    }
}
