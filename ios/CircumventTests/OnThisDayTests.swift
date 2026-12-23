import XCTest
@testable import Circumvent

@MainActor
final class OnThisDayTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func chat(_ id: String = "c1", created: Date) -> Chat {
        Chat(id: id, memberIds: ["alice", "bob"], createdBy: "alice", createdAt: created, updatedAt: created)
    }

    private func message(
        _ id: String, _ type: MessageType = .image, at date: Date, from sender: String = "alice",
        deleted: Bool = false
    ) -> Message {
        Message(
            id: id, chatId: "c1", senderId: sender, type: type,
            mediaPath: type == .text ? nil : "chats/c1/media/\(sender)/\(id)",
            createdAt: date, isDeleted: deleted
        )
    }

    private func windows(_ chats: [Chat], now: Date) -> [OnThisDay.Window] {
        OnThisDay.windows(for: chats, now: now, calendar: calendar).sorted { $0.day.start < $1.day.start }
    }

    // MARK: - Days

    func testOneWindowPerEarlierYearCoveringTheWholeLocalDay() {
        let found = windows([chat(created: date(2026, 1, 5))], now: date(2028, 12, 23, 23, 30))
        XCTAssertEqual(found.map(\.day), [
            DateInterval(start: date(2026, 12, 23, 0), end: date(2026, 12, 24, 0)),
            DateInterval(start: date(2027, 12, 23, 0), end: date(2027, 12, 24, 0))
        ])
    }

    func testNoWindowsInAChatsFirstYear() {
        XCTAssertEqual(windows([chat(created: date(2026, 1, 5))], now: date(2026, 12, 23)), [])
    }

    func testDaysBeforeTheChatExistedAreSkippedButItsFirstDayCounts() {
        let created = chat(created: date(2026, 12, 23, 15))
        XCTAssertEqual(windows([created], now: date(2027, 12, 22)), [])
        XCTAssertEqual(windows([created], now: date(2027, 12, 23)).count, 1)
    }

    func testFebruary29OnlyMatchesLeapYears() {
        let found = windows([chat(created: date(2027, 1, 1))], now: date(2032, 2, 29))
        XCTAssertEqual(found.map(\.day.start), [date(2028, 2, 29, 0)])
    }

    func testYearsAgo() {
        let now = date(2028, 12, 23, 1)
        XCTAssertEqual(OnThisDay.yearsAgo(date(2027, 12, 23, 23), now: now, calendar: calendar), "1 year ago")
        XCTAssertEqual(OnThisDay.yearsAgo(date(2026, 12, 23), now: now, calendar: calendar), "2 years ago")
    }

    func testOnlyLivePhotos() {
        let day = date(2026, 12, 23)
        let photos = OnThisDay.photos(in: [
            message("photo", at: day), message("deleted", at: day, deleted: true),
            message("video", .video, at: day), message("voice", .audio, at: day), message("text", .text, at: day)
        ])
        XCTAssertEqual(photos.map(\.id), ["photo"])
    }

    // MARK: - Keeping current

    private final class FakeSource: OnThisDaySource {
        typealias Update = Result<(messages: [Message], isFromCache: Bool), Error>
        var active: [OnThisDay.Window: (Update) -> Void] = [:]
        var started = 0

        func listenToMessages(
            in window: OnThisDay.Window, onChange: @escaping (Update) -> Void
        ) -> () -> Void {
            started += 1
            active[window] = onChange
            return { self.active[window] = nil }
        }

        func send(_ messages: [Message], fromCache: Bool = false) {
            for onChange in active.values { onChange(.success((messages, fromCache))) }
        }
    }

    private let source = FakeSource()
    private var now: Date { date(2027, 12, 23) }
    private var photoDay: Date { date(2026, 12, 23) }

    private func started() -> OnThisDayPhotos {
        let photos = OnThisDayPhotos(source: source)
        photos.update(uid: "alice", chats: [chat(created: date(2026, 1, 1))], now: now, calendar: calendar)
        return photos
    }

    private func ids(_ photos: OnThisDayPhotos, blocked: [String] = []) -> [String] {
        photos.photos(blockedUids: blocked).map(\.id)
    }

    func testNothingUntilTheServerConfirms() {
        let photos = started()
        source.send([message("p", at: photoDay)], fromCache: true)
        XCTAssertEqual(ids(photos), [])
        source.send([message("p", at: photoDay)])
        XCTAssertEqual(ids(photos), ["p"])
        source.send([message("p", at: photoDay)], fromCache: true)
        XCTAssertEqual(ids(photos), ["p"], "going offline keeps confirmed photos")
    }

    func testDeletedPhotoDisappearsAlsoOffline() {
        let photos = started()
        source.send([message("a", at: photoDay), message("b", at: photoDay)])
        source.send([message("a", at: photoDay, deleted: true), message("b", at: photoDay)], fromCache: true)
        XCTAssertEqual(ids(photos), ["b"])
    }

    func testBlockedPeoplesPhotosAreLeftOut() {
        let photos = started()
        source.send([message("a", at: photoDay), message("b", at: photoDay, from: "bob")])
        XCTAssertEqual(ids(photos, blocked: ["bob"]), ["a"])
    }

    func testLeavingTheChatRemovesItsPhotos() {
        let photos = started()
        source.send([message("p", at: photoDay)])
        photos.update(uid: "alice", chats: [], now: now, calendar: calendar)
        XCTAssertEqual(ids(photos), [])
        XCTAssertTrue(source.active.isEmpty)
    }

    func testNextDayReplacesThePhotos() {
        let photos = started()
        source.send([message("p", at: photoDay)])
        photos.update(
            uid: "alice", chats: [chat(created: date(2026, 1, 1))], now: date(2027, 12, 24), calendar: calendar
        )
        XCTAssertEqual(ids(photos), [])
        XCTAssertEqual(source.active.keys.map(\.day.start), [date(2026, 12, 24, 0)])
    }

    func testSigningOutClearsAndStops() {
        let photos = started()
        source.send([message("p", at: photoDay)])
        photos.update(uid: nil, chats: [], now: now, calendar: calendar)
        XCTAssertEqual(ids(photos), [])
        XCTAssertTrue(source.active.isEmpty)
    }

    func testUpdatingAgainKeepsListenersButRetriesAFailedOne() {
        let photos = started()
        let chats = [chat(created: date(2026, 1, 1))]
        photos.update(uid: "alice", chats: chats, now: now, calendar: calendar)
        XCTAssertEqual(source.started, 1)

        source.send([message("p", at: photoDay)])
        source.active.values.first?(.failure(ChatRepositoryError.chatMissing))
        XCTAssertEqual(ids(photos), [])
        photos.update(uid: "alice", chats: chats, now: now, calendar: calendar)
        XCTAssertEqual(source.started, 2)
    }

    func testStoppingKeepsPhotosForWhenTheScreenComesBack() {
        let photos = started()
        source.send([message("p", at: photoDay)])
        photos.stop()
        XCTAssertTrue(source.active.isEmpty)
        XCTAssertEqual(ids(photos), ["p"])
    }
}
