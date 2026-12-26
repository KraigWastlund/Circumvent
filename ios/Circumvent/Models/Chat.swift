import Foundation

/// The part of a chat's background photo that whoever set it chose to show, as fractions
/// (0...1) of the photo. Screens have different shapes, so each one draws the full photo so
/// that this part stays in view; see `visible(photo:screen:)`.
struct BackgroundArea: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct Chat: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var memberIds: [String]
    var isGroup: Bool
    var dmKey: String?
    var title: String?
    var createdBy: String
    var createdAt: Date
    var updatedAt: Date
    var lastMessageText: String?
    var lastMessageSenderId: String?
    var lastMessageAt: Date?
    var typingUserIds: [String]
    /// From app versions before #259 and #260. Newer ones write `chats/{chatId}/typing/{uid}`.
    var typingAt: [String: Date]
    var lastReadAt: [String: Date]
    /// When each person last chose Mark as Unread. See `ReadReceiptLogic.isMarkedUnread`.
    var markedUnreadAt: [String: Date]
    /// Set when a person deletes the chat from their list. See `isHidden(for:)`.
    var hiddenAt: [String: Date]
    var mutedBy: [String: Bool]
    /// Names people chose for this chat only, by uid. See `ChatDisplayName`.
    var memberDisplayNames: [String: String]
    /// Shared by every member; nil until someone picks a style.
    var threadStyle: ThreadStyle?
    /// Storage path of the background image every member sees; nil for none.
    var backgroundPath: String?
    /// The part of the background to keep in view; nil shows the photo's center.
    var backgroundArea: BackgroundArea?

    init(
        id: String,
        memberIds: [String],
        isGroup: Bool = false,
        dmKey: String? = nil,
        title: String? = nil,
        createdBy: String,
        createdAt: Date,
        updatedAt: Date,
        lastMessageText: String? = nil,
        lastMessageSenderId: String? = nil,
        lastMessageAt: Date? = nil,
        typingUserIds: [String] = [],
        typingAt: [String: Date] = [:],
        lastReadAt: [String: Date] = [:],
        markedUnreadAt: [String: Date] = [:],
        hiddenAt: [String: Date] = [:],
        mutedBy: [String: Bool] = [:],
        memberDisplayNames: [String: String] = [:],
        threadStyle: ThreadStyle? = nil,
        backgroundPath: String? = nil,
        backgroundArea: BackgroundArea? = nil
    ) {
        self.id = id
        self.memberIds = memberIds
        self.isGroup = isGroup
        self.dmKey = dmKey
        self.title = title
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastMessageText = lastMessageText
        self.lastMessageSenderId = lastMessageSenderId
        self.lastMessageAt = lastMessageAt
        self.typingUserIds = typingUserIds
        self.typingAt = typingAt
        self.lastReadAt = lastReadAt
        self.markedUnreadAt = markedUnreadAt
        self.hiddenAt = hiddenAt
        self.mutedBy = mutedBy
        self.memberDisplayNames = memberDisplayNames
        self.threadStyle = threadStyle
        self.backgroundPath = backgroundPath
        self.backgroundArea = backgroundArea
    }

    func isMuted(by userId: String) -> Bool {
        mutedBy[userId] == true
    }

    /// They deleted the chat from their list, and there is no newer message. The same rule as
    /// in `unreadChatCount` in firebase/functions/src/push.ts.
    func isHidden(for userId: String) -> Bool {
        guard let hiddenAt = hiddenAt[userId] else { return false }
        guard let lastMessageAt else { return true }
        return lastMessageAt <= hiddenAt
    }

    /// The time to save when hiding this chat; nil without messages, for the server's time.
    /// Not the time now: hidden while offline, the chat would also hide messages that arrived
    /// before this reached the server. A millisecond later, because `Date` rounds Firestore's times.
    var timeToHide: Date? {
        lastMessageAt?.addingTimeInterval(0.001)
    }

    func isMember(_ userId: String) -> Bool {
        memberIds.contains(userId)
    }

    var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        return "Chat"
    }
}
