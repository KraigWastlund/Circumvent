import Foundation

/// A birthday or event: private, shared with one chat, or from someone's profile.
///
/// A profile entry belongs to one person, who picks the chats it's shared with. They have the
/// original; everyone else sees a copy the server puts in each of those chats.
///
/// Keep the date rules in step with functions/src/events.ts, which sends the reminders.
struct FamilyEvent: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case birthday, event
    }

    enum Reminder: String, CaseIterable, Sendable {
        /// Only with a time.
        case hour
        /// 9 AM on the day itself. Only without a time.
        case sameDay
        case day, week

        static func choices(hasTime: Bool) -> [Reminder] {
            hasTime ? [.hour, .day, .week] : [.sameDay, .day, .week]
        }

        /// The closest choice when a time is added or removed.
        func adjusted(hasTime: Bool) -> Reminder {
            if Self.choices(hasTime: hasTime).contains(self) { return self }
            return hasTime ? .hour : .sameDay
        }

        func label(hasTime: Bool) -> String {
            switch self {
            case .hour: return "1 hour before"
            case .sameDay: return "That day at 9 AM"
            case .day: return hasTime ? "1 day before" : "1 day before at 9 AM"
            case .week: return hasTime ? "1 week before" : "1 week before at 9 AM"
            }
        }
    }

    struct Time: Equatable, Sendable {
        var hour: Int
        var minute: Int
    }

    var id: String
    /// nil when it's private.
    var chatId: String?
    var kind: Kind
    /// For a birthday, whose it is.
    var title: String
    /// Birthdays have no year: nobody has to share their age.
    var year: Int?
    var month: Int
    var day: Int
    /// nil for birthdays and events that last all day.
    var time: Time?
    /// Zone of the date and time.
    var timeZone: TimeZone
    var reminder: Reminder
    var createdBy: String
    /// Only for profile entries: the chats it's shared with. For someone else's, the ones this
    /// person can see it in. Empty while its owner keeps it to themselves.
    var sharedWith: [String]?
    /// Whose profile this copy is from. nil for originals and everything else.
    var profileOwner: String?

    static let maxTitleLength = 80
    /// Same limit as in the Firestore rules.
    static let maxSharedChats = 100

    /// This person's own profile entry, not a copy of someone else's.
    var isOwnProfileEntry: Bool { chatId == nil && sharedWith != nil }

    /// Someone else's profile entry can only be changed by them.
    var isEditable: Bool { profileOwner == nil }

    var isPrivate: Bool { chatId == nil && (sharedWith ?? []).isEmpty }

    /// What to list for `uid` in one chat, or everywhere without one. A profile entry comes up
    /// once, however many chats it's in, and as the original for its owner.
    static func shown(_ events: [FamilyEvent], inChat chatId: String?, uid: String) -> [FamilyEvent] {
        var copies: [String: FamilyEvent] = [:]
        var shown: [FamilyEvent] = []
        for event in events {
            if let eventChatId = event.chatId {
                guard let owner = event.profileOwner else {
                    shown.append(event)
                    continue
                }
                guard owner != uid else { continue }
                // Copies have the same id in every chat.
                var copy = copies[event.id] ?? event
                copy.sharedWith = ((copy.sharedWith ?? []) + [eventChatId]).sorted()
                copies[event.id] = copy
            } else if chatId.map({ event.sharedWith?.contains($0) == true }) ?? true {
                shown.append(event)
            }
        }
        return shown + copies.values
    }

    /// When it is, for someone in `calendar`'s time zone: the start of a timed event, else the
    /// start of the day. For a birthday, the next one, today included.
    func date(now: Date, calendar: Calendar = .gregorianCurrent) -> Date {
        if let year, let time {
            return Self.date(year, month, day, time, in: calendar.inZone(timeZone))
        }
        if let year {
            return Self.date(year, month, day, nil, in: calendar)
        }
        let today = calendar.startOfDay(for: now)
        let thisYear = birthday(in: calendar.component(.year, from: now), calendar: calendar)
        return thisYear >= today
            ? thisYear
            : birthday(in: calendar.component(.year, from: now) + 1, calendar: calendar)
    }

    /// True from the day after an event. Birthdays always come back.
    func isPast(now: Date, calendar: Calendar = .gregorianCurrent) -> Bool {
        kind == .event && date(now: now, calendar: calendar) < calendar.startOfDay(for: now)
    }

    /// The next reminder, or nil if an event's reminder time has passed.
    func nextReminder(after now: Date) -> Date? {
        let calendar = Calendar.gregorianCurrent.inZone(timeZone)
        let days: [Date]
        if let year {
            days = [Self.date(year, month, day, time, in: calendar)]
        } else {
            // A reminder a week before January 3 is in the year before, so look two years on.
            let thisYear = calendar.component(.year, from: now)
            days = (thisYear...thisYear + 2).map { birthday(in: $0, calendar: calendar) }
        }
        return days.lazy.map { reminderDate(for: $0, calendar: calendar) }.first { $0 > now }
    }

    private func reminderDate(for date: Date, calendar: Calendar) -> Date {
        if reminder == .hour { return date.addingTimeInterval(-3600) }
        let daysBefore = reminder == .week ? 7 : reminder == .day ? 1 : 0
        let day = calendar.date(byAdding: .day, value: -daysBefore, to: date) ?? date
        guard time == nil else { return day }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    /// February 29 is celebrated on February 28 in other years.
    private func birthday(in year: Int, calendar: Calendar) -> Date {
        let isLeapYear = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let day = month == 2 && day == 29 && !isLeapYear ? 28 : day
        return Self.date(year, month, day, nil, in: calendar)
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ time: Time?, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: time?.hour ?? 0, minute: time?.minute ?? 0
        )) ?? .distantPast
    }

    /// 29 for February.
    static func daysIn(month: Int) -> Int {
        [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
    }

    /// Soonest first; past events apart, latest first.
    static func sorted(
        _ events: [FamilyEvent],
        now: Date,
        calendar: Calendar = .gregorianCurrent
    ) -> (upcoming: [FamilyEvent], past: [FamilyEvent]) {
        let dated = events
            .map { (event: $0, date: $0.date(now: now, calendar: calendar)) }
            .sorted { ($0.date, $0.event.title, $0.event.id) < ($1.date, $1.event.title, $1.event.id) }
            .map(\.event)
        return (
            dated.filter { !$0.isPast(now: now, calendar: calendar) },
            dated.filter { $0.isPast(now: now, calendar: calendar) }.reversed()
        )
    }
}

// MARK: - Firestore fields

extension FamilyEvent {
    /// nil for a document this version can't show.
    init?(id: String, chatId: String?, data: [String: Any]) {
        guard let kind = (data["kind"] as? String).flatMap(Kind.init),
              let title = data["title"] as? String,
              let date = data["date"] as? String,
              let reminder = (data["reminder"] as? String).flatMap(Reminder.init),
              let createdBy = data["createdBy"] as? String else { return nil }
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == (kind == .birthday ? 2 : 3),
              let month = parts.dropLast().last, (1...12).contains(month),
              let day = parts.last, (1...Self.daysIn(month: month)).contains(day) else { return nil }
        var time: Time?
        if let text = data["time"] as? String {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            guard kind == .event, parts.count == 2 else { return nil }
            time = Time(hour: parts[0], minute: parts[1])
        }
        self.init(
            id: id,
            chatId: chatId,
            kind: kind,
            title: title,
            year: kind == .birthday ? nil : parts[0],
            month: month,
            day: day,
            time: time,
            timeZone: (data["timeZone"] as? String).flatMap(TimeZone.init(identifier:)) ?? .current,
            reminder: reminder,
            createdBy: createdBy,
            sharedWith: chatId == nil ? data["sharedWith"] as? [String] : nil,
            profileOwner: chatId == nil ? nil : data["profileOwner"] as? String
        )
    }

    var dateField: String {
        let monthAndDay = String(format: "%02d-%02d", month, day)
        return year.map { String(format: "%04d-", $0) + monthAndDay } ?? monthAndDay
    }

    var timeField: String? {
        time.map { String(format: "%02d:%02d", $0.hour, $0.minute) }
    }
}

extension Calendar {
    /// Dates are stored in the Gregorian calendar, whichever one the device shows.
    static var gregorianCurrent: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    func inZone(_ timeZone: TimeZone) -> Calendar {
        var calendar = self
        calendar.timeZone = timeZone
        return calendar
    }
}

// MARK: - Editing

/// What's entered on the add and edit screen.
struct FamilyEventDraft: Equatable {
    var kind: FamilyEvent.Kind = .birthday
    var title = ""
    /// Only its month and day count. The picker needs a year, but it's never saved.
    var birthdayDate: Date
    /// Date, and time if `hasTime`, of an event.
    var eventDate: Date
    var hasTime = false
    var reminder: FamilyEvent.Reminder = .day
    /// nil keeps it private.
    var chatId: String?
    /// Only for this person's own profile entries: the chats they turned on.
    var sharedWith: Set<String>?

    /// A new profile entry, shared with nobody yet. `name` is the person's own.
    static func profileEntry(_ kind: FamilyEvent.Kind, name: String) -> FamilyEventDraft {
        var draft = FamilyEventDraft(chatId: nil)
        draft.kind = kind
        draft.title = kind == .birthday ? name : ""
        draft.sharedWith = []
        return draft
    }

    init(chatId: String?, now: Date = Date(), calendar: Calendar = .gregorianCurrent) {
        self.chatId = chatId
        birthdayDate = now
        // The next full hour, tomorrow.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        eventDate = calendar.nextDate(
            after: tomorrow, matching: DateComponents(minute: 0), matchingPolicy: .nextTime
        ) ?? tomorrow
    }

    init(_ event: FamilyEvent, now: Date = Date(), calendar: Calendar = .gregorianCurrent) {
        self.init(chatId: event.chatId, now: now, calendar: calendar)
        kind = event.kind
        title = event.title
        reminder = event.reminder
        sharedWith = event.sharedWith.map(Set.init)
        if event.kind == .birthday {
            // The latest one, today included. February 29 goes back to a leap year.
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            birthdayDate = calendar.nextDate(
                after: tomorrow,
                matching: DateComponents(month: event.month, day: event.day, hour: 12),
                matchingPolicy: .strict,
                direction: .backward
            ) ?? now
        } else {
            eventDate = event.date(now: now, calendar: calendar)
            hasTime = event.time != nil
        }
    }

    var usesTime: Bool { kind == .event && hasTime }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The event to save. `original` is the one being edited.
    func event(
        id: String,
        uid: String,
        replacing original: FamilyEvent? = nil,
        calendar: Calendar = .gregorianCurrent
    ) -> FamilyEvent {
        let isBirthday = kind == .birthday
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: isBirthday ? birthdayDate : eventDate
        )
        return FamilyEvent(
            id: id,
            chatId: chatId,
            kind: kind,
            title: trimmedTitle,
            year: isBirthday ? nil : parts.year,
            month: parts.month ?? 1,
            day: parts.day ?? 1,
            time: usesTime ? .init(hour: parts.hour ?? 0, minute: parts.minute ?? 0) : nil,
            // A time is entered in this device's zone. A whole day keeps the zone it had, so
            // someone in another one fixing a typo doesn't move everybody's reminder.
            timeZone: usesTime ? calendar.timeZone : original?.timeZone ?? calendar.timeZone,
            reminder: reminder.adjusted(hasTime: usesTime),
            createdBy: original?.createdBy ?? uid,
            sharedWith: sharedWith?.sorted()
        )
    }
}
