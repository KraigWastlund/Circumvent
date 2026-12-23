import Foundation

/// An open invite to a group. The person isn't a member, and can't read the group, until
/// they accept. Written only by the server.
struct GroupInvite: Identifiable, Equatable, Sendable {
    var id: String { "\(chatId)/\(uid)" }
    var chatId: String
    /// The invited person.
    var uid: String
    var invitedBy: String
    var inviterName: String?
    /// The group's name when the invite was made.
    var title: String?
    var createdAt: Date

    /// "Kraig invited you to “Family”".
    var message: String {
        "\(inviterName ?? "Someone") invited you to \(title.map { "“\($0)”" } ?? "a group")"
    }

    static func newestFirst(_ invites: [GroupInvite]) -> [GroupInvite] {
        invites.sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }
}
