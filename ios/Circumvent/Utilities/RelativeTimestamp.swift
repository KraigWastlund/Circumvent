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

    /// The date line between days in a chat: "Today", "Yesterday", "Mon, Dec 21", and with
    /// the year when it isn't this year.
    static func dayTitle(
        for date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).month(.abbreviated).day()
        let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(isThisYear ? style : style.year())
    }

    static func messageTime(from date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
