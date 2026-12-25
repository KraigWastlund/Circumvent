import Foundation
import Observation

/// Replying to a message: what can be replied to and what the quote shows. Pure logic (no
/// Firebase / SwiftUI) so it can be unit tested.
///
/// A reply stores only the ID of the original. The quote is built from the original as it is
/// now, so an edit shows up in it and a deletion takes its content away everywhere at once.
/// Mirrors `isValidReplyTo` in `firebase/firestore.rules`.
extension MessageReply {
    static let unavailableLabel = "Original message unavailable"
    static let loadingLabel = "Loading…"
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

    /// IDs that messages reply to but that aren't among them.
    static func originalsNotLoaded(_ messages: [Message]) -> Set<String> {
        Set(messages.compactMap(\.replyToId)).subtracting(messages.map(\.id))
    }

    /// - Parameters:
    ///   - original: The message replied to, or nil if it doesn't exist.
    ///   - isHidden: It is in Invisible Ink and wasn't tapped yet.
    static func quote(
        of original: Message?, senderName: String, senderColorHex: String?, isHidden: Bool = false
    ) -> ReplyQuote {
        guard let original else { return ReplyQuote(text: unavailableLabel) }
        guard !original.isDeleted else {
            return ReplyQuote(originalId: original.id, text: MessageDeletion.deletedLabel)
        }
        let oneLine = (isHidden ? MessageEffect.hiddenLabel : MessageHelpers.previewText(for: original))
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
        if message.isPoll { return "chart.bar.xaxis" }
        if let game = message.liveGame { return game.mode.symbol }
        switch message.type {
        case .image: return "photo"
        case .video: return "video"
        case .audio: return "mic"
        case .text, .memberAdded, .listChange: return nil
        }
    }
}

/// Keeps the originals that aren't in the loaded part of a chat up to date, so their quotes show
/// edits and lose the content once deleted. Use from the main thread.
@Observable
final class QuotedOriginals {
    /// Starts listening to one message and returns how to stop. Reports nil when it doesn't exist.
    typealias Listen = (_ id: String, _ onChange: @escaping (Message?) -> Void) -> () -> Void

    private(set) var messages: [String: Message] = [:]
    private(set) var missingIds: Set<String> = []
    @ObservationIgnored private var cancels: [String: () -> Void] = [:]

    /// Listens to exactly these messages from now on.
    func watch(_ ids: Set<String>, listen: Listen, onChange: @escaping (Message) -> Void) {
        for id in cancels.keys where !ids.contains(id) { cancels.removeValue(forKey: id)?() }
        for id in ids where cancels[id] == nil {
            cancels[id] = listen(id) { [weak self] message in
                guard let self else { return }
                if let message {
                    if self.messages[id] != message { self.messages[id] = message }
                    if self.missingIds.contains(id) { self.missingIds.remove(id) }
                    onChange(message)
                } else {
                    self.messages[id] = nil
                    self.missingIds.insert(id)
                }
            }
        }
    }

    func stop() {
        cancels.values.forEach { $0() }
        cancels = [:]
    }

    deinit { stop() }
}

/// What a reply shows of the message it answers.
struct ReplyQuote: Equatable {
    /// The message to jump to; nil when it doesn't exist.
    var originalId: String?
    /// nil when the original was deleted, doesn't exist or is still loading.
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
