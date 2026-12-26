import Foundation
import Security

/// The unread count for the complication, which runs apart from the watch app. In a keychain group
/// that both can read, like the iPhone app's sign-in for its share extension.
struct WatchUnreadStore {
    struct Unread: Codable, Equatable {
        var count: Int
        var madeAt: Date
    }

    static let widgetKind = "YakYakUnread"

    private static var query: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "YakYakUnread",
            kSecAttrAccount as String: "count"
        ]
        if let group = Bundle.main.object(forInfoDictionaryKey: "KeychainAccessGroup") as? String, !group.isEmpty {
            query[kSecAttrAccessGroup as String] = group
        }
        return query
    }

    static func load() -> Unread? {
        var query = query
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Unread.self, from: data)
    }

    /// Whether `new` says something else than `old`, and isn't older.
    static func isNews(_ new: Unread, after old: Unread?) -> Bool {
        guard let old else { return true }
        return new.madeAt >= old.madeAt && new.count != old.count
    }

    /// Returns true when the complication has to be drawn again.
    static func save(_ unread: Unread) -> Bool {
        let old = load()
        if let old, unread.madeAt < old.madeAt { return false }
        guard let data = try? JSONEncoder().encode(unread) else { return false }
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        if SecItemUpdate(query as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
        }
        return isNews(unread, after: old)
    }
}
