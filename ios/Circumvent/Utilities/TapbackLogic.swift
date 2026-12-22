import Foundation

struct TapbackAggregate: Equatable, Identifiable {
    var id: String { tapback.rawValue }
    var tapback: Tapback
    var count: Int
    var includesCurrentUser: Bool
    var userIds: [String]
}

enum TapbackLogic {
    static func toggled(_ current: Tapback?, tapped: Tapback) -> Tapback? {
        current == tapped ? nil : tapped
    }

    static func applying(_ tapped: Tapback, from userId: String, to reactions: [String: Tapback]) -> [String: Tapback] {
        var updated = reactions
        if let next = toggled(reactions[userId], tapped: tapped) {
            updated[userId] = next
        } else {
            updated.removeValue(forKey: userId)
        }
        return updated
    }

    static func aggregates(from reactions: [String: Tapback], currentUid: String) -> [TapbackAggregate] {
        Tapback.allCases.compactMap { tapback in
            let userIds = reactions.compactMap { uid, value in value == tapback ? uid : nil }.sorted()
            guard !userIds.isEmpty else { return nil }
            return TapbackAggregate(
                tapback: tapback,
                count: userIds.count,
                includesCurrentUser: userIds.contains(currentUid),
                userIds: userIds
            )
        }
    }

    static func inspectorText(userIds: [String], names: [String: String]) -> String {
        let labels = userIds.map { names[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.compactMap { name in
            (name?.isEmpty == false) ? name : nil
        }
        return labels.isEmpty ? "Reactions" : labels.joined(separator: ", ")
    }
}
