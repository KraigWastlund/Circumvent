import Foundation

struct Chat: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var memberIds: [String]
    var memberPhones: [String: String]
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
    var typingAt: [String: Date]
    var lastReadAt: [String: Date]
    var mutedBy: [String: Bool]
    /// Shared by every member; nil until someone picks a style.
    var threadStyle: ThreadStyle?
    /// Storage path of the background image every member sees; nil for none.
    var backgroundPath: String?

    init(
        id: String,
        memberIds: [String],
        memberPhones: [String: String] = [:],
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
        mutedBy: [String: Bool] = [:],
        threadStyle: ThreadStyle? = nil,
        backgroundPath: String? = nil
    ) {
        self.id = id
        self.memberIds = memberIds
        self.memberPhones = memberPhones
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
        self.mutedBy = mutedBy
        self.threadStyle = threadStyle
        self.backgroundPath = backgroundPath
    }

    func isMuted(by userId: String) -> Bool {
        mutedBy[userId] == true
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
