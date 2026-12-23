import Foundation

/// Why someone is reported. Raw values match `REPORT_REASONS` in the Cloud Functions.
enum ReportReason: String, CaseIterable, Identifiable, Sendable {
    case harassment, sexual, violence, spam, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .harassment: return "Harassment or bullying"
        case .sexual: return "Sexual content"
        case .violence: return "Violence or threats"
        case .spam: return "Spam or scam"
        case .other: return "Something else"
        }
    }
}

/// Who or what is being reported.
struct ReportTarget: Identifiable, Equatable, Sendable {
    var chatId: String
    var uid: String
    var name: String
    /// Set when one message is reported instead of the person.
    var messageId: String?

    var id: String { "\(chatId)/\(uid)/\(messageId ?? "")" }

    static let maximumNoteLength = 1000

    /// The note as sent. The server counts UTF-16 units, so this does too.
    static func note(_ raw: String) -> String {
        var note = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while note.utf16.count > maximumNoteLength { note.removeLast() }
        return note
    }
}

enum ModerationLogic {
    /// Other people's messages, except deleted ones (nothing left to look at) and system lines.
    static func canReport(_ message: Message, currentUid: String?) -> Bool {
        guard let currentUid, !currentUid.isEmpty else { return false }
        return !message.isDeleted && !message.isSystem && message.senderId != currentUid
    }

    /// The other person in a 1:1 chat, when the current user has blocked them.
    static func blockedPerson(in chat: Chat?, currentUid: String?, blockedUids: [String]) -> String? {
        guard let chat, !chat.isGroup, let currentUid,
              let other = ChatIdentity.otherMemberId(in: chat, currentUid: currentUid),
              blockedUids.contains(other) else { return nil }
        return other
    }
}

/// Removing people from a group. Mirrors `isLeaveOrRemoveMemberUpdate` in the Firestore rules.
enum GroupMembership {
    /// Only the group's creator can remove someone, and leaves with Leave group instead.
    static func canRemove(_ uid: String, from chat: Chat, currentUid: String?) -> Bool {
        guard let currentUid else { return false }
        return chat.isGroup && chat.createdBy == currentUid && uid != currentUid
            && chat.isMember(uid) && chat.isMember(currentUid)
    }

    /// The members left after removing `uid`, or nil if they aren't in the group.
    static func removing(
        _ uid: String,
        memberIds: [String],
        memberPhones: [String: String]
    ) -> (memberIds: [String], memberPhones: [String: String])? {
        guard memberIds.contains(uid) else { return nil }
        var phones = memberPhones
        phones.removeValue(forKey: uid)
        return (memberIds.filter { $0 != uid }, phones)
    }
}
