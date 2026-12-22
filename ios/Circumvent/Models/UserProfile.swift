import Foundation

struct UserProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String { uid }
    var uid: String
    var phoneNumber: String
    var displayName: String
    var avatarColor: String
    var photoURL: String?
    var fcmTokens: [String: String]
    var createdAt: Date
    var updatedAt: Date

    init(
        uid: String,
        phoneNumber: String,
        displayName: String,
        avatarColor: String,
        photoURL: String? = nil,
        fcmTokens: [String: String] = [:],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.uid = uid
        self.phoneNumber = phoneNumber
        self.displayName = displayName
        self.avatarColor = avatarColor
        self.photoURL = photoURL
        self.fcmTokens = fcmTokens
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
    var photoURL: String? = nil
    var updatedAt: Date

    var initials: String {
        AvatarPalette.initials(from: displayName)
    }
}

struct PhoneLookup: Equatable, Hashable, Sendable {
    var e164: String
    var uid: String
    var displayName: String
}
