import Foundation
import SwiftUI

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

    /// For a new reaction and the scroll that makes room for it. Both must use this one: then what
    /// is below the message stays where it is, and what is above moves up. Shorter than the wait
    /// in `ChatAutoScrollTracker.finishScrollToBottom`, which would cut it off.
    static let animationDuration: TimeInterval = 0.25
    static let animation = Animation.easeInOut(duration: animationDuration)

    /// Whether reactions are all that changed, and every message that had some still does. Without
    /// its last reaction a message gets shorter, and the list then moves at once, not animated.
    static func onlyAddsReactions(old: [Message], new: [Message]) -> Bool {
        guard old.count == new.count else { return false }
        var hasChange = false
        for (before, after) in zip(old, new) where before != after {
            guard isSame(before, after, exceptSending: false),
                  before.tapbacks.isEmpty || !after.tapbacks.isEmpty else { return false }
            hasChange = true
        }
        return hasChange
    }

    /// `messages` without "Sending…" on the ones that were `shown` as sent and only got a reaction
    /// since. Firestore reports a message as unsent while the user's reaction to it is on its way,
    /// which would swap the status lines back and forth while the reaction appears.
    static func keepingSent(_ messages: [Message], shown: [Message]) -> [Message] {
        guard messages.contains(where: \.isSending) else { return messages }
        let sent = Dictionary(shown.filter { !$0.isSending }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return messages.map { message in
            guard message.isSending, let before = sent[message.id],
                  isSame(before, message, exceptSending: true) else { return message }
            var message = message
            message.isSending = false
            return message
        }
    }

    /// Whether two versions of a message are the same apart from their reactions.
    private static func isSame(_ before: Message, _ after: Message, exceptSending: Bool) -> Bool {
        var before = before
        before.tapbacks = after.tapbacks
        if exceptSending { before.isSending = after.isSending }
        return before == after
    }

    static func inspectorText(userIds: [String], names: [String: String]) -> String {
        let labels = userIds.map { names[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.compactMap { name in
            (name?.isEmpty == false) ? name : nil
        }
        return labels.isEmpty ? "Reactions" : labels.joined(separator: ", ")
    }
}
