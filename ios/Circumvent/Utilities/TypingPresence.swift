import Foundation

enum TypingPresence {
    /// Longer than `throttle`, so a late pulse or a clock that is a little off doesn't make it flicker.
    static let expiry: TimeInterval = 8.5
    static let throttle: TimeInterval = 5

    /// The latest time per person, from the typing documents and from older app versions.
    static func combined(_ typingAt: [String: Date], olderVersions: [String: Date]) -> [String: Date] {
        typingAt.merging(olderVersions) { max($0, $1) }
    }

    static func activeTypistIds(
        typingAt: [String: Date],
        excluding currentUid: String,
        now: Date = Date()
    ) -> [String] {
        typingAt.compactMap { uid, date in
            guard uid != currentUid else { return nil }
            return now.timeIntervalSince(date) <= expiry ? uid : nil
        }
        .sorted()
    }

    /// Whether an open chat looks different at `new` than at `old`: someone's typing ran out, or
    /// a new day started, which changes the date lines.
    static func showsChange(
        from old: Date,
        to new: Date,
        typingAt: [String: Date],
        excluding currentUid: String,
        calendar: Calendar = .current
    ) -> Bool {
        !calendar.isDate(old, inSameDayAs: new)
            || activeTypistIds(typingAt: typingAt, excluding: currentUid, now: old)
                != activeTypistIds(typingAt: typingAt, excluding: currentUid, now: new)
    }

    static func indicatorText(names: [String]) -> String? {
        let cleaned = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        switch cleaned.count {
        case 0:
            return nil
        case 1:
            return "\(cleaned[0]) is typing…"
        default:
            return "\(cleaned.count) people are typing…"
        }
    }

    static func shouldPublish(lastPublishedAt: Date?, now: Date = Date()) -> Bool {
        guard let lastPublishedAt else { return true }
        return now.timeIntervalSince(lastPublishedAt) >= throttle
    }
}

/// What this device has told the others about its typing in one chat, so nothing is written twice.
/// A class, so that changing it doesn't update the thread.
final class TypingPulse {
    private var publishedAt: Date?

    /// The user typed. True when that has to be published now.
    func typed(now: Date = Date()) -> Bool {
        guard TypingPresence.shouldPublish(lastPublishedAt: publishedAt, now: now) else { return false }
        publishedAt = now
        return true
    }

    /// The user sent, emptied the box or left. True when something was published that has to go.
    func stopped() -> Bool {
        defer { publishedAt = nil }
        return publishedAt != nil
    }
}
