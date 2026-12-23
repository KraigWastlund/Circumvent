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
        // The menu's reactions first, in its order; then the others in a fixed order.
        let others = Set(reactions.values).subtracting(Tapback.quickPicks).sorted { $0.rawValue < $1.rawValue }
        return (Tapback.quickPicks + others).compactMap { tapback in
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

    /// What the long-press menu offers. The user's own reaction is always there, so tapping it
    /// again can remove it.
    static func menuChoices(current: Tapback?) -> [Tapback] {
        guard let current, !Tapback.quickPicks.contains(current) else { return Tapback.quickPicks }
        return Tapback.quickPicks + [current]
    }

    /// The first emoji in typed or pasted text that can be a reaction.
    static func firstReaction(in text: String) -> Tapback? {
        text.lazy.compactMap { Tapback(rawValue: String($0)) }.first
    }

    static func inspectorText(userIds: [String], names: [String: String]) -> String {
        let labels = userIds.map { names[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.compactMap { name in
            (name?.isEmpty == false) ? name : nil
        }
        return labels.isEmpty ? "Reactions" : labels.joined(separator: ", ")
    }
}
