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

    /// The reactions this person uses most, most used first; the defaults fill the other spots.
    /// Equal counts keep the order of the defaults.
    static func quickPicks(counts: [Tapback: Int]) -> [Tapback] {
        let defaults = Tapback.quickPicks
        func rank(_ tapback: Tapback) -> Int { defaults.firstIndex(of: tapback) ?? defaults.count }
        let used = counts.filter { $0.value > 0 }.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            let ranks = (rank(a.key), rank(b.key))
            return ranks.0 != ranks.1 ? ranks.0 < ranks.1 : a.key.rawValue < b.key.rawValue
        }.map(\.key)
        return Array((used + defaults.filter { !used.contains($0) }).prefix(defaults.count))
    }

    /// What the long-press menu offers. The user's own reaction is always there, so tapping it
    /// again can remove it.
    static func menuChoices(current: Tapback?, counts: [Tapback: Int] = [:]) -> [Tapback] {
        let picks = quickPicks(counts: counts)
        guard let current, !picks.contains(current) else { return picks }
        return picks + [current]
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
