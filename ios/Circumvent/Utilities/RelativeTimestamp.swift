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

    /// The time next to a message when the thread is pulled to the left. The date lines tell
    /// which day it is.
    static func messageTime(
        for date: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        date.formatted(Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone
        ))
    }

    /// A message's time with its day, for VoiceOver and deleted messages: "3:07 AM" today, then "Yesterday 11:48 PM", "Monday 11:48 PM"
    /// (up to three days ago, or earlier this week), and "Dec 18 11:48 PM", with the year when
    /// it isn't this year.
    static func messageStamp(
        for date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let time = messageTime(for: date, calendar: calendar, locale: locale)
        let daysAgo = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
        ).day ?? 0
        // A message can be slightly ahead of this phone's clock.
        if daysAgo <= 0 { return time }
        if daysAgo == 1 { return "Yesterday \(time)" }

        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if daysAgo <= 3 || calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) {
            return "\(date.formatted(style.weekday(.wide))) \(time)"
        }
        let day = style.month(.abbreviated).day()
        let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return "\(date.formatted(isThisYear ? day : day.year())) \(time)"
    }
}
