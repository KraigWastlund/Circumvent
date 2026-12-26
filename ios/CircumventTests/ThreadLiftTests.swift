import XCTest
@testable import Circumvent

@MainActor
final class ThreadLiftTests: XCTestCase {
    private let lift = ThreadLift()

    /// A chat of `height` in an 800-point list, `up` above its normal place.
    @discardableResult
    private func move(up: CGFloat, height: CGFloat = 3000, viewport: CGFloat = 800) -> Bool {
        let bottom = min(viewport, height) - up
        return lift.moved(
            content: CGRect(x: 0, y: bottom - height, width: 390, height: height), viewportHeight: viewport,
            topInset: 100, belowRows: 7
        )
    }

    func testSwipingOnAtTheBottomMakesRoomForAllMessagesToLeave() {
        move(up: 0)
        XCTAssertFalse(lift.isOpen)
        lift.dragBegan()
        move(up: 3)
        XCTAssertEqual(lift.space, 891)
        move(up: 800)
        XCTAssertFalse(lift.dragEnded())
        XCTAssertTrue(lift.isLifted)
    }

    func testWorksInAChatThatDoesNotFillTheScreen() {
        move(up: 0, height: 200)
        lift.dragBegan()
        move(up: 10, height: 200)
        XCTAssertEqual(lift.space, 891)
        XCTAssertEqual(lift.lift, 10)
    }

    func testStopsAtTheNewestMessageComingFromOlderOnes() {
        move(up: -500)
        lift.dragBegan()
        move(up: 20)
        XCTAssertFalse(lift.isOpen)
    }

    func testDoesNotOpenAgainInASwipeThatWentToOlderMessages() {
        move(up: 0)
        lift.dragBegan()
        move(up: 100)
        move(up: -100)
        XCTAssertFalse(lift.isOpen)
        move(up: 20)
        XCTAssertFalse(lift.isOpen)
    }

    func testDoesNotOpenWithoutAFinger() {
        move(up: 0)
        move(up: 40)
        XCTAssertFalse(lift.isOpen)
        lift.dragBegan()
        _ = lift.dragEnded()
        move(up: 40)
        XCTAssertFalse(lift.isOpen)
    }

    func testASmallSwipeGoesBack() {
        move(up: 0)
        lift.dragBegan()
        move(up: 40)
        XCTAssertTrue(lift.dragEnded())
    }

    func testTheSpaceIsGoneOnceTheMessagesAreBack() async throws {
        move(up: 0)
        lift.dragBegan()
        move(up: 300)
        _ = lift.dragEnded()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(lift.isOpen)
        move(up: 0)
        XCTAssertTrue(lift.isOpen, "an animated scroll may still be on its way")
        try await Task.sleep(for: .milliseconds(1000))
        XCTAssertFalse(lift.isOpen)
    }

    func testTheKeyboardBringsTheMessagesBackOnce() {
        move(up: 0)
        lift.dragBegan()
        move(up: 600)
        XCTAssertFalse(lift.dragEnded())
        XCTAssertFalse(move(up: 580, viewport: 770), "typing line")
        XCTAssertTrue(move(up: 300, viewport: 500))
        XCTAssertFalse(move(up: 200, viewport: 500))
        XCTAssertEqual(lift.space, 891, "less would move the messages")
    }

    func testANewMessageBringsTheMessagesBack() {
        XCTAssertFalse(lift.newestChanged(to: "a"))
        move(up: 0)
        XCTAssertFalse(lift.newestChanged(to: "b"), "not pushed up")
        lift.dragBegan()
        move(up: 600)
        XCTAssertFalse(lift.newestChanged(to: "b"), "only a reaction or status")
        XCTAssertTrue(lift.newestChanged(to: "c"))
    }

    func testANewestRowOffTheTopIsNotMissing() {
        let tracker = ChatAutoScrollTracker()
        tracker.viewportHeight = 800
        XCTAssertTrue(tracker.isMissingAtBottom("a"))
        let content = CGRect(x: 0, y: -2200, width: 390, height: 3000)
        _ = tracker.lift.moved(content: content, viewportHeight: 800, topInset: 0, belowRows: 7)
        tracker.lift.dragBegan()
        _ = tracker.lift.moved(content: content.offsetBy(dx: 0, dy: -700), viewportHeight: 800, topInset: 0, belowRows: 7)
        XCTAssertFalse(tracker.isMissingAtBottom("a"))
    }

    func testARowLaidOutAgainIsNotForgotten() {
        let tracker = ChatAutoScrollTracker()
        tracker.rowAppeared("a")
        tracker.rowMoved("a", to: CGRect(x: 0, y: 0, width: 10, height: 10))
        tracker.rowAppeared("a")
        XCTAssertFalse(tracker.forgetRow("a"))
        XCTAssertNotNil(tracker.rowFrames["a"])
        XCTAssertTrue(tracker.forgetRow("a"))
        XCTAssertNil(tracker.rowFrames["a"])
    }
}
