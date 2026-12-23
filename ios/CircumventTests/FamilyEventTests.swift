import XCTest
@testable import Circumvent

final class FamilyEventTests: XCTestCase {
    private let denver = TimeZone(identifier: "America/Denver")!
    private var calendar: Calendar { Calendar.gregorianCurrent.inZone(denver) }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    private func event(_ fields: [String: Any]) -> FamilyEvent? {
        let base: [String: Any] = [
            "kind": "birthday", "title": "Grandma", "date": "06-10",
            "timeZone": "America/Denver", "reminder": "day", "createdBy": "alice",
        ]
        return FamilyEvent(id: "e1", chatId: "c1", data: base.merging(fields) { $1 })
    }

    private func dinner(_ reminder: String, time: String? = "18:30") -> FamilyEvent {
        var fields: [String: Any] = ["kind": "event", "title": "Dinner", "date": "2027-01-05", "reminder": reminder]
        fields["time"] = time
        return event(fields)!
    }

    func testReadsAndWritesFields() {
        XCTAssertEqual(event([:])?.dateField, "06-10")
        XCTAssertNil(event([:])?.year)
        XCTAssertEqual(dinner("hour").dateField, "2027-01-05")
        XCTAssertEqual(dinner("hour").timeField, "18:30")
        for bad: [String: Any] in [
            ["kind": "party"], ["date": "2027-06-10"], ["date": "13-01"], ["date": "02-30"], ["date": ""],
            ["reminder": "never"], ["kind": "event"], ["time": "10:00"],
        ] {
            XCTAssertNil(event(bad), "\(bad)")
        }
    }

    // The same cases as functions/test/events.test.ts, which plans the reminders after the first.
    func testNextReminderMatchesTheServer() {
        func next(_ fields: [String: Any], _ now: String) -> Date? { event(fields)?.nextReminder(after: date(now)) }
        XCTAssertEqual(next([:], "2027-06-09T14:59:00Z"), date("2027-06-09T15:00:00Z"))
        XCTAssertEqual(next([:], "2027-06-09T15:00:00Z"), date("2028-06-09T15:00:00Z"))
        let january: [String: Any] = ["date": "01-03", "reminder": "week"]
        XCTAssertEqual(next(january, "2026-12-26T00:00:00Z"), date("2026-12-27T16:00:00Z"))
        XCTAssertEqual(next(january, "2026-12-27T16:00:00Z"), date("2027-12-27T16:00:00Z"))
        let leapDay: [String: Any] = ["date": "02-29", "reminder": "sameDay"]
        XCTAssertEqual(next(leapDay, "2027-01-01T00:00:00Z"), date("2027-02-28T16:00:00Z"))
        XCTAssertEqual(next(leapDay, "2028-01-01T00:00:00Z"), date("2028-02-29T16:00:00Z"))
    }

    func testEventReminders() {
        let now = date("2026-12-01T00:00:00Z")
        XCTAssertEqual(dinner("hour").nextReminder(after: now), date("2027-01-06T00:30:00Z"))
        XCTAssertEqual(dinner("day").nextReminder(after: now), date("2027-01-05T01:30:00Z"))
        XCTAssertEqual(dinner("week", time: nil).nextReminder(after: now), date("2026-12-29T16:00:00Z"))
        XCTAssertNil(dinner("hour").nextReminder(after: date("2027-01-06T00:30:00Z")))
    }

    func testBirthdaysComeBackAndEventsPass() {
        let evening = date("2027-06-11T03:00:00Z") // June 10 in Denver
        XCTAssertEqual(event([:])?.date(now: evening, calendar: calendar), date("2027-06-10T06:00:00Z"))
        let nextDay = date("2027-06-11T12:00:00Z")
        XCTAssertEqual(event([:])?.date(now: nextDay, calendar: calendar), date("2028-06-10T06:00:00Z"))
        XCTAssertEqual(event([:])?.isPast(now: nextDay, calendar: calendar), false)

        XCTAssertFalse(dinner("hour").isPast(now: date("2027-01-06T05:00:00Z"), calendar: calendar))
        XCTAssertTrue(dinner("hour").isPast(now: date("2027-01-06T08:00:00Z"), calendar: calendar))
    }

    func testSortsSoonestFirstWithPastEventsApart() {
        let sorted = FamilyEvent.sorted(
            [event([:])!, dinner("day"), event(["date": "03-01", "title": "Ben"])!],
            now: date("2027-02-01T12:00:00Z"),
            calendar: calendar
        )
        XCTAssertEqual(sorted.upcoming.map(\.title), ["Ben", "Grandma"])
        XCTAssertEqual(sorted.past.map(\.title), ["Dinner"])
    }

    func testDraftKeepsWhatItWasMadeFrom() {
        let now = date("2026-12-23T12:00:00Z")
        for original in [event([:])!, dinner("hour"), dinner("week", time: nil)] {
            let draft = FamilyEventDraft(original, now: now, calendar: calendar)
            XCTAssertEqual(draft.event(id: "e1", uid: "bob", replacing: original, calendar: calendar), original)
        }
    }

    func testEditingFromAnotherTimeZone() {
        let tokyo = calendar.inZone(TimeZone(identifier: "Asia/Tokyo")!)
        let now = date("2026-12-23T12:00:00Z")
        // A whole day keeps its date and zone.
        let allDay = dinner("day", time: nil)
        let allDayDraft = FamilyEventDraft(allDay, now: now, calendar: tokyo)
        XCTAssertEqual(allDayDraft.event(id: "e1", uid: "bob", replacing: allDay, calendar: tokyo), allDay)
        // A timed one is shown and saved in the editor's zone: the same moment.
        let timed = dinner("hour")
        let saved = FamilyEventDraft(timed, now: now, calendar: tokyo)
            .event(id: "e1", uid: "bob", replacing: timed, calendar: tokyo)
        XCTAssertEqual(saved.dateField, "2027-01-06")
        XCTAssertEqual(saved.timeField, "10:30")
        XCTAssertEqual(saved.nextReminder(after: now), timed.nextReminder(after: now))
    }

    func testNewDraftIsPrivateUnlessOpenedFromAChat() {
        XCTAssertNil(FamilyEventDraft(chatId: nil).chatId)
        XCTAssertEqual(FamilyEventDraft(chatId: "c1").chatId, "c1")
    }

    func testReminderFollowsWhetherThereIsATime() {
        XCTAssertEqual(FamilyEvent.Reminder.hour.adjusted(hasTime: false), .sameDay)
        XCTAssertEqual(FamilyEvent.Reminder.sameDay.adjusted(hasTime: true), .hour)
        XCTAssertEqual(FamilyEvent.Reminder.week.adjusted(hasTime: true), .week)
    }

    func testReminderBannerShowsInTheOpenChat() {
        XCTAssertTrue(NotificationRouting.isReminder(["type": "eventReminder", "chatId": "c1"]))
        XCTAssertFalse(NotificationRouting.isReminder(["type": "text", "chatId": "c1"]))
    }
}
