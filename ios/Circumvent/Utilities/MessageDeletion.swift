import Foundation

/// "Delete for everyone": who may delete what, what the deletion writes, and how the
/// tombstone reads. Pure logic (no Firebase / SwiftUI) so it can be unit tested.
///
/// Mirrors `firebase/firestore.rules`: only the sender may delete their own message, the
/// deletion is a soft delete that clears every content field, and a deleted message can
/// never be edited, reacted to, or deleted again.
enum MessageDeletion {
    /// Generic label when there's no name to show (also the chat-list fallback).
    static let deletedLabel = "Message deleted"

    /// Fields removed from the message document when it's deleted. Everything except
    /// `senderId`, `type`, `createdAt`, which the tombstone keeps.
    static let clearedFields: [String] = [
        "text", "formatting", "editedAt", "mediaPath", "thumbnailPath", "contentType",
        "width", "height", "durationSeconds", "sizeBytes", "waveform", "gif", "replyTo",
        "poll", "votes", "mentions",
        "reactions", "tapbacks", "readBy"
    ]

    /// Fields the tombstone keeps from the original message, plus the deletion markers.
    static let tombstoneFields: Set<String> = [
        "senderId", "type", "createdAt", "deleted", "deletedAt", "deletedBy"
    ]

    /// For now people can delete only their own posts, once.
    static func canDelete(_ message: Message, currentUid: String?) -> Bool {
        guard let currentUid, !currentUid.isEmpty else { return false }
        return !message.isDeleted && !message.isSystem && message.senderId == currentUid
    }

    /// Tombstones and system lines can't be reacted to (the rules reject it too).
    static func canReact(to message: Message) -> Bool {
        !message.isDeleted && !message.isSystem
    }

    /// Display name of whoever deleted the message, or nil when unknown.
    /// Falls back to the sender, since for now only the sender can delete.
    static func deleterName(for message: Message, names: [String: String]) -> String? {
        let deleterId = message.deletedBy ?? message.senderId
        guard let name = names[deleterId]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return nil
        }
        return name
    }

    /// "Message deleted by Kraig", or "Message deleted" when the name isn't known.
    /// - Parameter names: uid -> display name, only for people whose name is known.
    static func tombstoneText(for message: Message, names: [String: String]) -> String {
        guard let name = deleterName(for: message, names: names) else { return deletedLabel }
        return "\(deletedLabel) by \(name)"
    }

    /// Time line under the tombstone: when it was deleted (falls back to when it was sent
    /// while the server timestamp is still pending).
    static func tombstoneTimeText(for message: Message, now: Date = Date(), calendar: Calendar = .current) -> String {
        let date = message.deletedAt ?? message.createdAt
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) {
            return "Deleted \(time)"
        }
        return "Deleted \(date.formatted(date: .abbreviated, time: .omitted)), \(time)"
    }

    /// New chat-list preview when the deleted message is the chat's latest one; nil otherwise
    /// (an older message's deletion doesn't change the preview). System lines never become
    /// the preview, so one after the message doesn't count.
    static func chatPreviewAfterDeleting(
        _ message: Message,
        messages: [Message],
        deleterName: String?
    ) -> String? {
        guard messages.last(where: { !$0.isSystem })?.id == message.id else { return nil }
        let trimmed = deleterName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = trimmed.isEmpty ? deletedLabel : "\(deletedLabel) by \(trimmed)"
        return String(text.prefix(280))
    }

    /// Storage objects to remove: the media and thumbnail, only when they live in the
    /// sender's own folder of this chat (the only place Storage rules let them delete).
    static func storagePathsToDelete(for message: Message) -> [String] {
        let prefix = "chats/\(message.chatId)/media/\(message.senderId)/"
        return [message.mediaPath, message.thumbnailPath]
            .compactMap { $0 }
            .filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).contains("/") }
            .reduce(into: [String]()) { result, path in
                if !result.contains(path) { result.append(path) }
            }
    }
}
