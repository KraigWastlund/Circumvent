import Foundation

/// How a chat's thread looks. Any member picks it in Chat info / Group info; it is stored
/// on the chat document (`threadStyle`), so every member sees the same style.
/// Raw values are the Firestore wire values and must match `firestore.rules`.
enum ThreadStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case bubbles
    case leftAligned
    case compact
    case notes
    case stickyNote

    static let defaultStyle: ThreadStyle = .bubbles

    /// The style to show: the chat's shared style, else what this device saved for the
    /// chat before styles were shared, else the default.
    static func resolved(shared: ThreadStyle?, local: ThreadStyle?) -> ThreadStyle {
        shared ?? local ?? defaultStyle
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bubbles: return "Bubbles"
        case .leftAligned: return "Left Aligned"
        case .compact: return "Compact"
        case .notes: return "Notes"
        case .stickyNote: return "Sticky Note"
        }
    }

    var summary: String {
        switch self {
        case .bubbles: return "Yours on the right, others on the left."
        case .leftAligned: return "Everyone on the left, grouped by sender."
        case .compact: return "One tight line per message."
        case .notes: return "Each message on its own card."
        case .stickyNote: return "Paper notes stuck all over the board."
        }
    }

    /// Space between rows in the thread.
    var rowSpacing: CGFloat {
        switch self {
        case .bubbles: return 8
        case .leftAligned: return 2
        case .compact: return 4
        case .notes: return 10
        // Room for the strip of tape that sticks out above each note.
        case .stickyNote: return 14
        }
    }

    /// Extra space, on top of `rowSpacing`, above a message from someone other than the
    /// sender of the message before it.
    var senderChangeSpacing: CGFloat {
        switch self {
        case .compact: return 6
        case .bubbles, .leftAligned, .notes, .stickyNote: return 8
        }
    }
}
