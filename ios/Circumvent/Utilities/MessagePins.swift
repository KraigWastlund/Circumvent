import Foundation

/// A message pinned to the top of a chat, for everyone in it. `id` is the message's ID.
/// Holds nothing of the message itself, so an edit shows up in the pin and a deletion takes
/// its content away.
struct MessagePin: Identifiable, Equatable, Sendable {
    var id: String
    var pinnedBy: String
    var pinnedAt: Date
}

/// Pinning messages. Pure logic (no Firebase / SwiftUI) so it can be unit tested.
/// Mirrors the `pins` rules in `firebase/firestore.rules`.
enum MessagePins {
    /// Newest pins the thread loads.
    static let maxListed = 50

    /// Tombstones and system lines can't be pinned.
    static func canPin(_ message: Message) -> Bool {
        !message.isDeleted && !message.isSystem
    }

    /// Pins to show: only those whose message is known and not deleted. (App versions from
    /// before pins don't remove the pin when they delete a message.)
    static func shown(_ pins: [MessagePin], message: (String) -> Message?) -> [MessagePin] {
        pins.filter { message($0.id).map(canPin) ?? false }
    }

    /// Pinned messages that aren't in the loaded part of the chat.
    static func messagesNotLoaded(_ pins: [MessagePin], messages: [Message]) -> Set<String> {
        pins.isEmpty ? [] : Set(pins.map(\.id)).subtracting(messages.map(\.id))
    }

    static func pinnedByText(uid: String, currentUid: String?, name: String?) -> String {
        if uid == currentUid { return "Pinned by you" }
        guard let name, !name.isEmpty else { return "Pinned" }
        return "Pinned by \(name)"
    }
}

/// What the bar and the list show of a pinned message.
struct PinnedItem: Identifiable, Equatable {
    let id: String
    let quote: ReplyQuote
    let pinnedByText: String

    var accessibilityLabel: String {
        [quote.senderName, quote.text, pinnedByText].compactMap { $0 }.joined(separator: ", ")
    }
}
