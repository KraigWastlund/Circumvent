import Foundation

struct UserProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String { uid }
    var uid: String
    var phoneNumber: String
    var displayName: String
    var avatarColor: String
    /// Font color of this person's message bubbles; nil picks black or white by contrast (Auto).
    var bubbleTextColor: String?
    var photoURL: String?
    var fcmTokens: [String: String]
    /// How often this person added each reaction. Private to them.
    var reactionCounts: [Tapback: Int]
    var createdAt: Date
    var updatedAt: Date

    init(
        uid: String,
        phoneNumber: String,
        displayName: String,
        avatarColor: String,
        bubbleTextColor: String? = nil,
        photoURL: String? = nil,
        fcmTokens: [String: String] = [:],
        reactionCounts: [Tapback: Int] = [:],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.uid = uid
        self.phoneNumber = phoneNumber
        self.displayName = displayName
        self.avatarColor = avatarColor
        self.bubbleTextColor = bubbleTextColor
        self.photoURL = photoURL
        self.fcmTokens = fcmTokens
        self.reactionCounts = reactionCounts
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var initials: String {
        AvatarPalette.initials(from: displayName)
    }
}

struct PublicProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String { uid }
    var uid: String
    var displayName: String
    var avatarColor: String
    /// nil is Auto, as in `UserProfile`.
    var bubbleTextColor: String? = nil
    var photoURL: String? = nil
    var updatedAt: Date

    var initials: String {
        AvatarPalette.initials(from: displayName)
    }
}

extension PublicProfile {
    init(_ profile: UserProfile) {
        self.init(
            uid: profile.uid,
            displayName: profile.displayName,
            avatarColor: profile.avatarColor,
            bubbleTextColor: profile.bubbleTextColor,
            photoURL: profile.photoURL,
            updatedAt: profile.updatedAt
        )
    }

    /// The name, color and photo to show for `uid`. The signed-in user's come from their own
    /// profile document, the one Settings edits, so they never wait on the public card.
    static func shown(
        for uid: String,
        own: UserProfile?,
        publicProfiles: [String: PublicProfile]
    ) -> PublicProfile? {
        if let own, own.uid == uid { return PublicProfile(own) }
        return publicProfiles[uid]
    }
}

/// The name and colors entered in Settings.
struct ProfileEdit: Equatable, Sendable {
    var displayName: String
    var avatarColor: String
    /// nil is Auto.
    var bubbleTextColor: String?

    var hasValidName: Bool {
        (1...40).contains(displayName.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    /// What still has to be saved, or nil if nothing changed. A name that can't be saved
    /// keeps the old one, so it doesn't hold back a new color.
    func unsaved(comparedTo saved: UserProfile) -> ProfileEdit? {
        let name = hasValidName
            ? displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            : saved.displayName
        guard name != saved.displayName
            || avatarColor.caseInsensitiveCompare(saved.avatarColor) != .orderedSame
            || bubbleTextColor?.uppercased() != saved.bubbleTextColor?.uppercased() else { return nil }
        return ProfileEdit(displayName: name, avatarColor: avatarColor, bubbleTextColor: bubbleTextColor)
    }
}

struct PhoneLookup: Equatable, Hashable, Sendable {
    var e164: String
    var uid: String
    var displayName: String
}
