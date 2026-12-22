import Foundation

struct Message: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var chatId: String
    var senderId: String
    var type: MessageType
    var text: String?
    var mediaPath: String?
    /// M3: downscaled JPEG (photo thumbnail or video poster frame) in Storage.
    var thumbnailPath: String?
    var contentType: String?
    var width: Int?
    var height: Int?
    var durationSeconds: Double?
    var sizeBytes: Int?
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
        thumbnailPath: String? = nil,
        contentType: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationSeconds: Double? = nil,
        sizeBytes: Int? = nil,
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
        self.thumbnailPath = thumbnailPath
        self.contentType = contentType
        self.width = width
        self.height = height
        self.durationSeconds = durationSeconds
        self.sizeBytes = sizeBytes
        self.createdAt = createdAt
        self.tapbacks = tapbacks
        self.readReceipts = readReceipts
    }

    var isMedia: Bool { type == .image || type == .video }

    /// Storage path of the JPEG to show in the bubble: the thumbnail when present,
    /// else the full photo. Videos without a poster frame return nil (never decode MP4 as an image).
    var previewImagePath: String? {
        if let thumbnailPath, !thumbnailPath.isEmpty { return thumbnailPath }
        return type == .image ? mediaPath : nil
    }
}
