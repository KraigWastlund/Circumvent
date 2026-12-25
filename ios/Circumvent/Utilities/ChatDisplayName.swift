import Foundation

/// The optional Display Name: a name people see in chats instead of someone's regular profile
/// name. Set for every chat in Settings (`chatDisplayName`), or for one chat in its info
/// (`Chat.memberDisplayNames`), which wins.
enum ChatDisplayName {
    static let maxLength = 40

    enum Source: Equatable {
        case thisChat
        case everyChat
        case profileName
    }

    /// The trimmed name, or nil when there is nothing to show.
    static func clean(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    /// What fits in the field. Counts as strictly as the Firestore rules can, where an emoji is
    /// more than one character, so a name that can be typed can also be saved.
    static func limited(_ entry: String) -> String {
        var entry = entry
        while entry.utf16.count > maxLength { entry.removeLast() }
        return entry
    }

    static func source(for uid: String, in chat: Chat?, profile: PublicProfile?) -> Source {
        if clean(chat?.memberDisplayNames[uid]) != nil { return .thisChat }
        return clean(profile?.chatDisplayName) == nil ? .profileName : .everyChat
    }

    /// The name to show for `uid` in `chat`, or nil when none is known yet.
    static func name(for uid: String, in chat: Chat?, profile: PublicProfile?) -> String? {
        clean(chat?.memberDisplayNames[uid]) ?? clean(profile?.chatDisplayName) ?? clean(profile?.displayName)
    }
}

extension [String: PublicProfile] {
    /// The cards of the chat's members, with the names to show in that chat.
    func named(in chat: Chat) -> [String: PublicProfile] {
        var result: [String: PublicProfile] = [:]
        for uid in chat.memberIds {
            guard var profile = self[uid] else { continue }
            profile.displayName = ChatDisplayName.name(for: uid, in: chat, profile: profile) ?? profile.displayName
            result[uid] = profile
        }
        return result
    }
}
