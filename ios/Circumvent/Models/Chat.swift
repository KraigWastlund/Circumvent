import Foundation

struct Chat: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var memberIds: [String]
    var title: String?
    var createdBy: String
    var createdAt: Date
    var updatedAt: Date
    var lastMessageText: String?
    var lastMessageAt: Date?
    var typingUserIds: [String]

    init(
        id: String,
        memberIds: [String],
        title: String? = nil,
        createdBy: String,
        createdAt: Date,
        updatedAt: Date,
        lastMessageText: String? = nil,
        lastMessageAt: Date? = nil,
        typingUserIds: [String] = []
    ) {
        self.id = id
        self.memberIds = memberIds
        self.title = title
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastMessageText = lastMessageText
        self.lastMessageAt = lastMessageAt
        self.typingUserIds = typingUserIds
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
