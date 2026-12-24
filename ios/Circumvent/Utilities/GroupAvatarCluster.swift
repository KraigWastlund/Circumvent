import Foundation

/// What a chat list row shows about the people in a group. This part, whose avatars go in the
/// cluster, is also used by the share extension.
enum ChatListRowLogic {
    static let maxClusterCircles = 4

    struct Cluster: Equatable {
        /// Members who get their own circle, in a stable order.
        var memberIds: [String]
        /// Members left out, shown as a "+N" circle. 0 when everyone fits.
        var overflow: Int
    }

    /// The other members, creator first and then in member order, so a group's cluster
    /// doesn't rearrange as messages come in. Someone alone in a group sees themselves.
    static func cluster(for chat: Chat, currentUid: String, maxCircles: Int = maxClusterCircles) -> Cluster {
        var seen = Set<String>()
        let ordered = (chat.memberIds.filter { $0 == chat.createdBy } + chat.memberIds)
            .filter { seen.insert($0).inserted }
        let others = ordered.filter { $0 != currentUid }
        let people = others.isEmpty ? ordered : others
        guard people.count > maxCircles else { return Cluster(memberIds: people, overflow: 0) }
        let shown = max(maxCircles - 1, 0)
        return Cluster(memberIds: Array(people.prefix(shown)), overflow: people.count - shown)
    }
}
