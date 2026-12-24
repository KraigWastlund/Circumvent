import Foundation

/// A person returned by the `searchUsersByName` callable. Only the public card
/// fields: the server never sends phone numbers.
struct DirectoryPerson: Identifiable, Equatable, Hashable, Codable, Sendable {
    var id: String { uid }
    var uid: String
    var displayName: String
    var avatarColor: String
    var photoURL: String?
}

/// Pure rules for the Group info "Search by name" field (mirrors the
/// limits enforced by the Cloud Function).
enum MemberSearchLogic {
    static let minimumQueryLength = 2
    static let maximumQueryLength = 40
    static let debounce: Duration = .milliseconds(300)

    /// The trimmed query to send, or nil when it is too short to search.
    static func searchableQuery(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumQueryLength else { return nil }
        return String(trimmed.prefix(maximumQueryLength))
    }

    /// Message shown under the field when a search finished with no matches.
    static func noResultsMessage(for query: String) -> String {
        "No one on Yak Yak matches “\(query)”."
    }
}

/// Callable error codes we show specific copy for (gRPC / Functions codes).
enum MemberDirectoryFailure: Equatable {
    case signedOut
    case rateLimited
    case alreadyMember
    case notAMember
    case personNotFound
    /// Already answered, or everyone left the group.
    case inviteGone
    case unavailable
    /// failed-precondition / invalid-argument: the server's message is user facing
    /// (e.g. "This group is full (16 members).").
    case server(String)
    case other(String)

    var message: String {
        switch self {
        case .signedOut: return "Sign in again to continue."
        case .rateLimited: return "Too many searches. Wait a minute and try again."
        case .alreadyMember: return "That person is already in this group."
        case .notAMember: return "You are no longer a member of this group."
        case .personNotFound: return "That person is not on Yak Yak."
        case .inviteGone: return "That invite is no longer available."
        case .unavailable: return "Couldn't reach Yak Yak. Check your connection and try again."
        case .server(let message), .other(let message): return message
        }
    }
}
