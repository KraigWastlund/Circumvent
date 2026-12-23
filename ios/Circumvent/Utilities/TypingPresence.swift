import Foundation

enum TypingPresence {
    static let expiry: TimeInterval = 6
    static let throttle: TimeInterval = 2.5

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
