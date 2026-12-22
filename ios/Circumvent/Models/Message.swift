import Foundation

struct Message: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var chatId: String
    var senderId: String
    var type: MessageType
    var text: String?
    var mediaPath: String?
    var createdAt: Date
    var tapbacks: [String: Tapback]
    var readReceipts: [ReadReceipt]

    init(
        id: String,
        chatId: String,
        senderId: String,
        type: MessageType,
        text: String? = nil,
        mediaPath: String? = nil,
        createdAt: Date,
        tapbacks: [String: Tapback] = [:],
        readReceipts: [ReadReceipt] = []
    ) {
        self.id = id
        self.chatId = chatId
        self.senderId = senderId
        self.type = type
        self.text = text
        self.mediaPath = mediaPath
        self.createdAt = createdAt
        self.tapbacks = tapbacks
        self.readReceipts = readReceipts
    }
}
