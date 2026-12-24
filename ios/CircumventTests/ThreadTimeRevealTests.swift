import SwiftUI
import XCTest
@testable import Circumvent

final class ThreadTimeRevealTests: XCTestCase {
    func testFollowsTheFingerToTheLeftOnly() {
        XCTAssertEqual(ThreadTimeReveal.offset(translation: 40, width: 72), 0)
        XCTAssertEqual(ThreadTimeReveal.offset(translation: 0, width: 72), 0)
        XCTAssertEqual(ThreadTimeReveal.offset(translation: -40, width: 72), 40)
        XCTAssertEqual(ThreadTimeReveal.offset(translation: -72, width: 72), 72)
    }

    func testGivesWayLessPastTheTimes() {
        let offsets = stride(from: CGFloat(72), through: 400, by: 8).map {
            ThreadTimeReveal.offset(translation: -$0, width: 72)
        }
        XCTAssertEqual(offsets, offsets.sorted())
        XCTAssertLessThan(offsets.last ?? .infinity, 72 * 1.4)
    }

    func testOnlyAClearDragToTheLeftStarts() {
        XCTAssertTrue(ThreadTimeReveal.startsReveal(translation: CGPoint(x: -10, y: 2)))
        XCTAssertFalse(ThreadTimeReveal.startsReveal(translation: CGPoint(x: 10, y: 0)))
        XCTAssertFalse(ThreadTimeReveal.startsReveal(translation: CGPoint(x: -10, y: 9)))
        XCTAssertFalse(ThreadTimeReveal.startsReveal(translation: CGPoint(x: -1, y: -12)))
        XCTAssertFalse(ThreadTimeReveal.startsReveal(translation: .zero))
    }

    @MainActor func testReleaseHidesTheTimes() {
        let reveal = ThreadTimeReveal()
        reveal.drag(translation: -50, width: 72)
        XCTAssertEqual(reveal.offset, 50)
        reveal.release()
        XCTAssertEqual(reveal.offset, 0)
    }

    /// The drag is found on the scroll view around the rows, next to its own pan.
    @MainActor func testAddsOnePanToTheScrollView() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ScrollView {
            Color.gray.frame(height: 2000).revealsSentTimes(ThreadTimeReveal(), isEnabled: true)
        })
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))

        func scrollView(in view: UIView) -> UIScrollView? {
            view as? UIScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        let scroll = try XCTUnwrap(scrollView(in: window))
        let pans = (scroll.gestureRecognizers ?? []).filter { $0.delegate is SentTimePanHandler }
        XCTAssertEqual(pans.count, 1)
        XCTAssertEqual(pans.first?.isEnabled, true)
    }

    func testTimeHasNoDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 23, minute: 48)))
        let time = RelativeTimestamp.messageTime(for: date, calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(time.replacingOccurrences(of: "\u{202F}", with: " "), "11:48 PM")
    }
}
