import Foundation

enum RelativeTimestamp {
    static func string(from date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 45 {
            return "Just now"
        }
        if seconds < 3600 {
            let minutes = max(1, Int(seconds / 60))
            return "\(minutes)m"
        }
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday"
        }
        if seconds < 60 * 60 * 24 * 6 {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    static func messageTime(from date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
