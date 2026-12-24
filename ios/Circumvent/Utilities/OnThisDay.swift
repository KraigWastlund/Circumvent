import Foundation

/// Photos shared in the user's chats on today's date in earlier years.
enum OnThisDay {
    /// Today's date in one earlier year, in one chat.
    struct Window: Hashable, Sendable {
        var chatId: String
        var day: DateInterval
    }

    /// One window per chat and earlier year in which the chat already existed.
    static func windows(for chats: [Chat], now: Date, calendar: Calendar) -> Set<Window> {
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        guard let thisYear = today.year else { return [] }
        var windows = Set<Window>()
        for chat in chats {
            let firstYear = calendar.component(.year, from: chat.createdAt)
            guard firstYear < thisYear else { continue }
            for year in firstYear..<thisYear {
                let wanted = DateComponents(year: year, month: today.month, day: today.day)
                // February 29 doesn't exist every year; the calendar would make it March 1.
                guard let date = calendar.date(from: wanted),
                      calendar.dateComponents([.year, .month, .day], from: date) == wanted,
                      let day = calendar.dateInterval(of: .day, for: date),
                      day.end > chat.createdAt else { continue }
                windows.insert(Window(chatId: chat.id, day: day))
            }
        }
        return windows
    }

    /// Photos that can be opened. Deleted ones and videos are left out.
    static func photos(in messages: [Message]) -> [Message] {
        ChatAlbum.items(from: messages).filter { $0.type == .image }
    }

    /// "1 year ago". Both dates are on the same day of the year.
    static func yearsAgo(_ date: Date, now: Date, calendar: Calendar) -> String {
        let years = calendar.component(.year, from: now) - calendar.component(.year, from: date)
        return years == 1 ? "1 year ago" : "\(years) years ago"
    }

    /// The calendar photo dates are compared in: always Gregorian, in the phone's time zone.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}
