import CryptoKit
import Foundation
import Security

/// Encrypts the text of messages before it is stored, so the database holds no readable text.
///
/// Stored form: "yy1:" + base64(12-byte nonce + AES-256-GCM ciphertext + 16-byte tag). Text
/// without that form is from before encryption and is shown as it is. Every chat has its own
/// key, which the server gives to its members; see `ChatKeys`.
/// Keep the same as `functions/src/messageCrypto.ts`.
enum MessageCipher {
    private static let prefix = "yy1:"
    private static let overhead = 12 + 16
    static let maxPreviewLength = 280

    private static func sealedData(_ text: String) -> Data? {
        guard text.hasPrefix(prefix), let data = Data(base64Encoded: String(text.dropFirst(prefix.count))),
              data.count >= overhead else { return nil }
        return data
    }

    static func isSealed(_ text: String) -> Bool {
        sealedData(text) != nil
    }

    static func seal(_ text: String, key: SymmetricKey) throws -> String {
        // The nonce has the standard size, so `combined` is never nil.
        guard let data = try AES.GCM.seal(Data(text.utf8), using: key).combined else {
            throw CryptoKitError.incorrectParameterSize
        }
        return prefix + data.base64EncodedString()
    }

    /// Nil when it isn't encrypted text, or not with this key.
    static func open(_ text: String, key: SymmetricKey) -> String? {
        guard let data = sealedData(text),
              let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return String(data: plain, encoding: .utf8)
    }

    /// The start of a message for the chat list. Emoji can be many characters to the server.
    static func preview(_ text: String) -> String {
        var preview = String(text.prefix(maxPreviewLength))
        while preview.unicodeScalars.count > maxPreviewLength { preview.removeLast() }
        return preview
    }
}

/// The keys of the signed-in user's chats, as the server last gave them.
struct ChatKeyring: Codable, Equatable {
    var uid: String
    /// Chat ID -> key.
    var keys: [String: Data]
    /// Whether to encrypt new messages. Off until everyone's app can read them.
    var encrypts: Bool
    var fetchedAt: Date

    func key(for chatId: String) -> SymmetricKey? {
        keys[chatId].map { SymmetricKey(data: $0) }
    }

    /// What to store for `text`. Plain without a key: the server encrypts it when it arrives.
    func textToStore(_ text: String, chatId: String) throws -> String {
        guard encrypts, let key = key(for: chatId) else { return text }
        return try MessageCipher.seal(text, key: key)
    }
}

/// Keeps the keyring in the keychain group shared with the share extension, so messages can be
/// read offline and from the background.
struct ChatKeyStore {
    var load: () throws -> ChatKeyring?
    /// Nil removes it.
    var save: (ChatKeyring?) -> Void

    struct Unavailable: Error {}

    static let keychain = ChatKeyStore(
        load: {
            for group in groups {
                var query = item(in: group)
                query[kSecReturnData as String] = true
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                if status == errSecSuccess, let data = result as? Data {
                    return try? JSONDecoder().decode(ChatKeyring.self, from: data)
                }
                // Locked since the last restart: it may well be there.
                if status == errSecInteractionNotAllowed { throw Unavailable() }
            }
            return nil
        },
        save: { keyring in
            groups.forEach { SecItemDelete(item(in: $0) as CFDictionary) }
            guard let keyring, let data = try? JSONEncoder().encode(keyring) else { return }
            for group in groups {
                var query = item(in: group)
                query[kSecValueData as String] = data
                query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                if SecItemAdd(query as CFDictionary, nil) == errSecSuccess { return }
            }
        }
    )

    /// The app's own group is for unsigned builds, which can't use the shared one.
    private static var groups: [String?] {
        let shared = Bundle.main.object(forInfoDictionaryKey: "KeychainAccessGroup") as? String
        return (shared?.isEmpty == false ? [shared] : []) + [nil]
    }

    private static func item(in group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ChatKeys",
            kSecAttrAccount as String: "keyring",
            kSecUseDataProtectionKeychain as String: true
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }
}
