import Foundation

enum MessageHelpers {
    static func previewText(for message: Message) -> String {
        if message.isDeleted { return MessageDeletion.deletedLabel }
        if message.isGif { return GifMessage.fallbackText }
        if let poll = message.poll { return PollMessage.previewText(for: poll) }
        if let game = message.liveGame { return game.mode.previewText }
        switch message.type {
        case .text:
            let trimmed = message.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "New message" : trimmed
        case .image:
            return "Photo"
        case .video:
            return "Video"
        case .audio:
            return "Voice message"
        case .memberAdded:
            let trimmed = message.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "Someone was added" : trimmed
        case .listChange:
            let trimmed = message.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "A list was updated" : trimmed
        }
    }

    /// Text that Copy and Select Text work on, exactly as the bubble shows it; nil for
    /// anything that isn't a text message with content. Also nil for a game card that only shows
    /// its text: the server wrote that, and it can't be edited.
    static func copyableText(for message: Message) -> String? {
        guard !message.isDeleted, !message.isGif, !message.isPoll, message.game == nil, message.type == .text,
              let trimmed = message.text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// What a text message's bubble shows: `previewText` with the message's formatting.
    static func richText(for message: Message) -> RichText {
        guard copyableText(for: message) != nil, let text = message.text else {
            return RichText(previewText(for: message))
        }
        return RichText(text: text, formatting: message.formatting).trimmed()
    }

    static func applyingTapback(_ tapback: Tapback, from userId: String, to message: Message) -> Message {
        var updated = message
        updated.tapbacks[userId] = tapback
        return updated
    }

    static func removingTapback(from userId: String, on message: Message) -> Message {
        var updated = message
        updated.tapbacks.removeValue(forKey: userId)
        return updated
    }

    static func markingRead(_ message: Message, by userId: String, at date: Date) -> Message {
        var updated = message
        updated.readReceipts.removeAll { $0.userId == userId }
        updated.readReceipts.append(ReadReceipt(userId: userId, readAt: date))
        return updated
    }

    static func isRead(_ message: Message, by userId: String) -> Bool {
        message.readReceipts.contains { $0.userId == userId }
    }
}
