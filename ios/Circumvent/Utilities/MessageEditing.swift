import Foundation

/// Editing your own text message: who may edit what, and what an edit changes. Pure logic
/// (no Firebase / SwiftUI) so it can be unit tested.
///
/// Mirrors `firebase/firestore.rules`: only the sender may edit, only the text of a live
/// text message, and every edit stamps `editedAt` so everyone sees it marked as edited.
enum MessageEditing {
    static let editedLabel = "Edited"
    /// Same limit as `isValidMessage` in the rules.
    static let maxLength = 4000

    static func canEdit(_ message: Message, currentUid: String?) -> Bool {
        guard let currentUid, !currentUid.isEmpty, message.senderId == currentUid else { return false }
        return MessageHelpers.copyableText(for: message) != nil
    }

    static func isTooLong(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > maxLength
    }

    /// The text to save, or nil when there is nothing to save: blank, too long, or the
    /// same as what the message already says.
    static func textToSave(_ entered: String, for message: Message) -> String? {
        let trimmed = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isTooLong(trimmed),
              trimmed != MessageHelpers.copyableText(for: message) else { return nil }
        return trimmed
    }

    /// New chat-list preview when the edited message is the chat's latest one; nil otherwise.
    /// System lines never become the preview, so one after the message doesn't count.
    static func chatPreviewAfterEditing(_ message: Message, newText: String, messages: [Message]) -> String? {
        guard messages.last(where: { !$0.isSystem })?.id == message.id else { return nil }
        return String(newText.prefix(280))
    }
}

/// An edit in progress: the message and the text the sheet starts with.
struct MessageEditDraft: Identifiable, Equatable {
    var message: Message
    var text: String
    /// Why the previous attempt to save this text failed.
    var errorText: String?

    var id: String { message.id }
}
