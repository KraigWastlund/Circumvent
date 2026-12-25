import Foundation

/// A message someone wants to come back to. Private to them. `id` is the message's ID. Holds
/// nothing of the message itself, so a deletion takes its content away here too.
struct MessageBookmark: Identifiable, Equatable, Sendable {
    var id: String
    var chatId: String
    var createdAt: Date
}

/// Bookmarking messages. Pure logic (no Firebase / SwiftUI) so it can be unit tested.
/// Mirrors `isValidBookmark` in `firebase/firestore.rules`.
enum MessageBookmarks {
    /// Tombstones and system lines can't be bookmarked, nor can a message the server doesn't
    /// have yet.
    static func canBookmark(_ message: Message) -> Bool {
        !message.isDeleted && !message.isSystem && !message.isSending
    }

    /// Bookmarks to show: messages in a chat the person left can't be read any more.
    static func shown(_ bookmarks: [MessageBookmark], chatIds: Set<String>) -> [MessageBookmark] {
        bookmarks.filter { chatIds.contains($0.chatId) }
    }

    /// Invisible Ink stays hidden in the list; the chat shows it after a tap.
    static func isHidden(_ message: Message) -> Bool {
        message.effect == .invisibleInk
    }
}
