import Foundation

/// Replying to a message: what can be replied to and what the quote shows. Pure logic (no
/// Firebase / SwiftUI) so it can be unit tested.
///
/// A reply stores only the ID of the original. The quote is built from the original as it is
/// now, so an edit shows up in it and a deletion takes its content away everywhere at once.
/// Mirrors `isValidReplyTo` in `firebase/firestore.rules`.
enum MessageReply {
    static let field = "replyTo"
    static let unavailableLabel = "Original message unavailable"
    /// More than two lines can show; keeps a very long original from being laid out in full.
    static let maxQuoteLength = 200

    /// Tombstones and system lines can't be replied to.
    static func canReply(to message: Message) -> Bool {
        !message.isDeleted && !message.isSystem
    }

    static func decode(_ value: Any?) -> String? {
        guard let id = value as? String, MediaPaths.isValidObjectId(id) else { return nil }
        return id
    }

    /// - Parameter original: The message replied to, or nil if it isn't in the thread.
    static func quote(of original: Message?, senderName: String, senderColorHex: String?) -> ReplyQuote {
        guard let original else { return ReplyQuote(text: unavailableLabel) }
        guard !original.isDeleted else {
            return ReplyQuote(originalId: original.id, text: MessageDeletion.deletedLabel)
        }
        let oneLine = MessageHelpers.previewText(for: original)
            .prefix(maxQuoteLength)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return ReplyQuote(
            originalId: original.id,
            senderName: senderName,
            senderColorHex: senderColorHex,
            text: oneLine,
            symbol: symbol(for: original),
            thumbnailPath: original.isMedia ? original.previewImagePath : nil
        )
    }

    private static func symbol(for message: Message) -> String? {
        switch message.type {
        case .image: return "photo"
        case .video: return "video"
        case .audio: return "mic"
        case .text, .memberAdded: return nil
        }
    }
}

/// What a reply shows of the message it answers.
struct ReplyQuote: Equatable {
    /// The message to jump to; nil when it isn't in the thread.
    var originalId: String?
    /// nil when the original was deleted or isn't in the thread.
    var senderName: String?
    var senderColorHex: String?
    var text: String
    var symbol: String?
    var thumbnailPath: String?

    var accessibilityLabel: String {
        guard let senderName else { return "Reply. \(text)" }
        return "Reply to \(senderName): \(text)"
    }
}
