import XCTest
@testable import Circumvent

final class ChatAutoScrollTests: XCTestCase {
    private let viewport: CGFloat = 600

    private struct Row: Identifiable, Equatable {
        let id: String
        var text: String
    }

    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    private func makeAtBottom(content: CGFloat = 2000) -> ChatAutoScroll {
        var state = ChatAutoScroll()
        _ = state.geometryChanged(contentHeight: content, viewportHeight: viewport, distanceFromBottom: 0, now: t0)
        return state
    }

    /// User scrolled up to read history and let go at `releasedAt` seconds.
    private func makeScrolledUp(releasedAt: TimeInterval = 0) -> ChatAutoScroll {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true, now: at(releasedAt - 1))
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1000, now: at(releasedAt - 0.5))
        _ = state.setUserManipulating(false, now: at(releasedAt))
        return state
    }

    // MARK: - Row frames

    func testRowThatComesBackToTheSamePlaceHasItsFrame() {
        let tracker = ChatAutoScrollTracker()
        let frame = CGRect(x: 0, y: 100, width: 300, height: 40)
        tracker.rowMoved("m1", to: frame)
        tracker.rowAppeared("m1")
        XCTAssertEqual(tracker.rowFrames, ["m1": frame])
        tracker.forgetRow("m1")
        XCTAssertEqual(tracker.rowFrames, [:])
        tracker.rowAppeared("m1")
        XCTAssertEqual(tracker.rowFrames, ["m1": frame])
    }

    func testRowThatIsGoneLeavesNoFrameBehind() {
        let tracker = ChatAutoScrollTracker()
        tracker.rowAppeared("m1")
        tracker.forgetRow("m1")
        tracker.rowMoved("m1", to: CGRect(x: 0, y: 100, width: 300, height: 40))
        XCTAssertEqual(tracker.rowFrames, [:])
    }

    // MARK: - Newest row missing (#261)

    private func trackerAtBottom() -> ChatAutoScrollTracker {
        let tracker = ChatAutoScrollTracker()
        tracker.state = makeAtBottom()
        tracker.viewportHeight = viewport
        return tracker
    }

    func testNewestRowThatIsNotLaidOutAtTheBottomIsMissing() {
        let tracker = trackerAtBottom()
        XCTAssertTrue(tracker.isMissingAtBottom("m1"))
        tracker.rowHeights["m1"] = 40
        XCTAssertFalse(tracker.isMissingAtBottom("m1"))
        tracker.forgetRow("m1")
        XCTAssertTrue(tracker.isMissingAtBottom("m1"))
    }

    func testNewestRowIsNotMissingWhileReadingOlderMessagesOrTouching() {
        let tracker = trackerAtBottom()
        tracker.state = makeScrolledUp()
        XCTAssertFalse(tracker.isMissingAtBottom("m1"))
        tracker.state = makeAtBottom()
        _ = tracker.state.setUserManipulating(true, now: t0)
        XCTAssertFalse(tracker.isMissingAtBottom("m1"))
        tracker.state = makeAtBottom()
        tracker.state.beginJump(now: t0)
        XCTAssertFalse(tracker.isMissingAtBottom("m1"))
    }

    func testScrollsAreNotAnimatedWhileTheThreadOpens() {
        let tracker = trackerAtBottom()
        XCTAssertNotNil(tracker.scrollAnimation(now: t0))
        tracker.opened(now: t0)
        XCTAssertNil(tracker.scrollAnimation(now: at(0.5)))
        XCTAssertNotNil(tracker.scrollAnimation(now: at(ChatAutoScroll.settleTime + 0.1)))
    }

    @MainActor
    func testRestingCheckRepeatsAtMostThreeTimes() async throws {
        let tracker = trackerAtBottom()
        var count = 0
        let done = expectation(description: "third check")
        tracker.whenResting {
            count += 1
            if count == 3 { done.fulfill() }
            return true
        }
        await fulfillment(of: [done], timeout: 10)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(count, 3)
    }

    // MARK: - At the bottom

    func testAtBottomNewInformationScrollsImmediately() {
        var state = makeAtBottom()
        XCTAssertTrue(state.isAtBottom)
        XCTAssertEqual(state.newInformationBelowFold(now: t0), .scrollNow)
    }

    func testAtBottomScrollsImmediatelyEvenRightAfterATouch() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true, now: at(0))
        _ = state.setUserManipulating(false, now: at(1))
        XCTAssertEqual(state.newInformationBelowFold(now: at(2)), .scrollNow)
    }

    func testWithinToleranceOfBottomCountsAsAtBottom() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true, now: at(0))
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 60, now: at(0.2))
        _ = state.setUserManipulating(false, now: at(1))
        XCTAssertEqual(state.newInformationBelowFold(now: at(2)), .scrollNow)
    }

    func testArrivingRowDoesNotMakeBottomCountAsScrolledUp() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true, now: at(0))
        _ = state.setUserManipulating(false, now: at(1))
        // The new row is measured (content grows) before the change is reported.
        _ = state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 300, now: at(2))
        XCTAssertTrue(state.isAtBottom)
        XCTAssertEqual(state.newInformationBelowFold(now: at(2)), .scrollNow)
    }

    func testThreadOpensAtBottom() {
        var state = ChatAutoScroll()
        // iOS 17 lays the content out top-aligned first.
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1400, now: t0)
        XCTAssertEqual(state.newInformationBelowFold(now: t0), .scrollNow)
    }

    // MARK: - Not at the bottom

    func testScrolledUpAndIdleFor20SecondsScrollsImmediately() {
        var state = makeScrolledUp(releasedAt: 0)
        XCTAssertFalse(state.isAtBottom)
        XCTAssertEqual(state.newInformationBelowFold(now: at(20)), .scrollNow)
        XCTAssertEqual(makeScrolledUp(releasedAt: 0).newInformationBelowFoldCopy(now: at(45)), .scrollNow)
    }

    func testScrolledUpAndActiveWithin20SecondsIsDelayedUntil20SecondsAfterLastTouch() {
        var state = makeScrolledUp(releasedAt: 0)
        XCTAssertEqual(state.newInformationBelowFold(now: at(5)), .scrollAt(at(20)))
        XCTAssertTrue(state.hasPendingScroll)
        // A timer firing early (or stale) does not scroll yet.
        XCTAssertEqual(state.delayElapsed(now: at(10)), .scrollAt(at(20)))
        XCTAssertEqual(state.delayElapsed(now: at(20)), .scrollNow)
        XCTAssertTrue(state.beginScrollToBottom(now: at(0)))
        XCTAssertFalse(state.hasPendingScroll)
        XCTAssertEqual(state.delayElapsed(now: at(21)), .none)
    }

    func testTouchDuringTheWaitRestartsThe20Seconds() {
        var state = makeScrolledUp(releasedAt: 0)
        XCTAssertEqual(state.newInformationBelowFold(now: at(5)), .scrollAt(at(20)))
        XCTAssertEqual(state.setUserManipulating(true, now: at(12)), .none)
        XCTAssertEqual(state.setUserManipulating(false, now: at(13)), .scrollAt(at(33)))
        // The old timer fires: too early now.
        XCTAssertEqual(state.delayElapsed(now: at(20)), .scrollAt(at(33)))
        XCTAssertEqual(state.delayElapsed(now: at(33)), .scrollNow)
    }

    func testStillTouchingWhenTheDelayEndsWaitsForRelease() {
        var state = makeScrolledUp(releasedAt: 0)
        XCTAssertEqual(state.newInformationBelowFold(now: at(5)), .scrollAt(at(20)))
        _ = state.setUserManipulating(true, now: at(19))
        XCTAssertEqual(state.delayElapsed(now: at(20)), .none)
        XCTAssertTrue(state.hasPendingScroll)
        XCTAssertEqual(state.setUserManipulating(false, now: at(25)), .scrollAt(at(45)))
    }

    func testKeyboardDoesNotResetTheTimer() {
        var state = makeScrolledUp(releasedAt: 0)
        XCTAssertEqual(state.newInformationBelowFold(now: at(5)), .scrollAt(at(20)))
        // Keyboard opens at 10 s and the composer grows at 15 s: viewport changes only.
        XCTAssertEqual(state.geometryChanged(contentHeight: 2000, viewportHeight: 300, distanceFromBottom: 1300, now: at(10)), .none)
        XCTAssertEqual(state.geometryChanged(contentHeight: 2000, viewportHeight: 280, distanceFromBottom: 1320, now: at(15)), .none)
        XCTAssertEqual(state.lastUserInteraction, at(0))
        XCTAssertEqual(state.delayElapsed(now: at(20)), .scrollNow)
    }

    func testKeyboardWhileIdleScrolledUpStillScrollsImmediately() {
        var state = makeScrolledUp(releasedAt: 0)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: 300, distanceFromBottom: 1300, now: at(30))
        XCTAssertEqual(state.newInformationBelowFold(now: at(31)), .scrollNow)
    }

    func testUserScrollingBackToBottomDuringTheWaitScrollsOnRelease() {
        var state = makeScrolledUp(releasedAt: 0)
        XCTAssertEqual(state.newInformationBelowFold(now: at(5)), .scrollAt(at(20)))
        _ = state.setUserManipulating(true, now: at(8))
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 0, now: at(9))
        XCTAssertEqual(state.setUserManipulating(false, now: at(10)), .scrollNow)
    }

    func testOwnScrollAnimationDoesNotCountAsScrolledUp() {
        var state = makeScrolledUp(releasedAt: 0)
        XCTAssertEqual(state.newInformationBelowFold(now: at(30)), .scrollNow)
        XCTAssertTrue(state.beginScrollToBottom(now: at(0)))
        // Intermediate offsets of our animation.
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 600, now: at(30.1))
        XCTAssertTrue(state.isAtBottom)
        XCTAssertEqual(state.lastUserInteraction, at(0))
        XCTAssertEqual(state.newInformationBelowFold(now: at(30.15)), .scrollNow)
    }

    func testUserScrollingUpCountsAsNotAtBottom() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true, now: at(0))
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 400, now: at(0.5))
        XCTAssertFalse(state.isAtBottom)
    }

    // MARK: - Touching

    func testNoScrollWhileTouchingThenScrollsOnReleaseAtBottom() {
        var state = makeAtBottom()
        XCTAssertEqual(state.setUserManipulating(true, now: at(0)), .none)
        XCTAssertEqual(state.newInformationBelowFold(now: at(1)), .none)
        XCTAssertTrue(state.hasPendingScroll)
        XCTAssertEqual(state.setUserManipulating(false, now: at(2)), .scrollNow)
        XCTAssertTrue(state.beginScrollToBottom(now: at(0)))
        XCTAssertFalse(state.hasPendingScroll)
    }

    func testHeldBackScrollFarFromBottomWaits20SecondsAfterRelease() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true, now: at(0))
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1200, now: at(0.5))
        XCTAssertEqual(state.newInformationBelowFold(now: at(1)), .none)
        XCTAssertEqual(state.setUserManipulating(false, now: at(3)), .scrollAt(at(23)))
    }

    func testReleaseWithoutNewInformationDoesNotScroll() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true, now: at(0))
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1200, now: at(0.5))
        XCTAssertEqual(state.setUserManipulating(false, now: at(1)), .none)
    }

    func testGrabbingListBeforeScrollRunsKeepsItPending() {
        var state = makeAtBottom()
        XCTAssertEqual(state.newInformationBelowFold(now: at(0)), .scrollNow)
        _ = state.setUserManipulating(true, now: at(0.01))
        XCTAssertFalse(state.beginScrollToBottom(now: at(0)))
        XCTAssertTrue(state.hasPendingScroll)
    }

    // MARK: - Layout changes

    func testContentSettlingAtBottomScrolls() {
        var state = makeAtBottom()
        // e.g. the last photo finished loading and grew by 300pt.
        XCTAssertEqual(state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 300, now: t0), .scrollNow)
    }

    func testOffsetOnlyChangesNeverScroll() {
        var state = makeAtBottom()
        XCTAssertEqual(state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 50, now: t0), .none)
        XCTAssertEqual(state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 500, now: t0), .none)
    }

    func testKeyboardKeepsBottomVisibleWhenAtBottom() {
        var state = makeAtBottom()
        XCTAssertEqual(state.geometryChanged(contentHeight: 2000, viewportHeight: 300, distanceFromBottom: 300, now: t0), .scrollNow)
        XCTAssertTrue(state.beginScrollToBottom(now: at(0)))
        // Composer grows by a line.
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: 300, distanceFromBottom: 0, now: t0)
        XCTAssertEqual(state.geometryChanged(contentHeight: 2000, viewportHeight: 280, distanceFromBottom: 20, now: t0), .scrollNow)
        XCTAssertNil(state.lastUserInteraction)
    }

    func testOlderHistoryGrowingContentWhileScrolledUpDoesNotScroll() {
        var state = makeScrolledUp()
        XCTAssertEqual(state.geometryChanged(contentHeight: 3000, viewportHeight: viewport, distanceFromBottom: 1000, now: at(30)), .none)
    }

    // MARK: - Change detection

    func testChangedIdsIncludesNewAndEditedRows() {
        let old = [Row(id: "a", text: "1"), Row(id: "b", text: "2")]
        let new = [Row(id: "a", text: "1"), Row(id: "b", text: "2 👍"), Row(id: "c", text: "3")]
        XCTAssertEqual(ChatAutoScroll.changedIds(old: old, new: new), ["b", "c"])
    }

    func testChangedIdsIgnoresOlderHistoryPagedInAbove() {
        let old = [Row(id: "c", text: "3"), Row(id: "d", text: "4")]
        let new = [Row(id: "a", text: "1"), Row(id: "b", text: "2"), Row(id: "c", text: "3"), Row(id: "d", text: "4")]
        XCTAssertEqual(ChatAutoScroll.changedIds(old: old, new: new), [])
    }

    func testChangedIdsOnFirstLoadIsEverything() {
        let new = [Row(id: "a", text: "1"), Row(id: "b", text: "2")]
        XCTAssertEqual(ChatAutoScroll.changedIds(old: [], new: new), ["a", "b"])
    }

    func testNewRowAfterLaidOutRowsIsBelowFold() {
        XCTAssertTrue(ChatAutoScroll.hasChangesBelowFold(
            changedIds: ["d"],
            orderedIds: ["a", "b", "c", "d"],
            rowBelowFold: ["b": false, "c": false]
        ))
    }

    func testChangeToRowPartlyBelowFoldCounts() {
        XCTAssertTrue(ChatAutoScroll.hasChangesBelowFold(
            changedIds: ["c"],
            orderedIds: ["a", "b", "c"],
            rowBelowFold: ["b": false, "c": true]
        ))
    }

    func testChangeToVisibleOrAboveRowDoesNotCount() {
        // "b" fully visible, "a" scrolled off the top (not laid out).
        XCTAssertFalse(ChatAutoScroll.hasChangesBelowFold(
            changedIds: ["a", "b"],
            orderedIds: ["a", "b", "c"],
            rowBelowFold: ["b": false, "c": false]
        ))
    }

    func testChangeBetweenTheFoldAndALongMessageFurtherDownCounts() {
        // "a" is on screen; "d" is very long, so it is laid out although it is far below.
        let laidOut = ["a": false, "b": true, "d": true]
        let ids = ["0", "a", "b", "c", "d"]
        XCTAssertTrue(ChatAutoScroll.hasChangesBelowFold(changedIds: ["c"], orderedIds: ids, rowBelowFold: laidOut))
        XCTAssertFalse(ChatAutoScroll.hasChangesBelowFold(changedIds: ["0"], orderedIds: ids, rowBelowFold: laidOut))
    }

    func testListMovedBySystemRightAfterOurScrollGoesBackToTheBottom() {
        func scrolledToBottom() -> ChatAutoScroll {
            var state = makeAtBottom()
            XCTAssertTrue(state.beginScrollToBottom(now: at(0)))
            _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 0, now: at(0.2))
            return state
        }
        func moveUp(_ state: inout ChatAutoScroll, at time: TimeInterval) -> ChatAutoScroll.Action {
            state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 900, now: at(time))
        }
        var state = scrolledToBottom()
        XCTAssertEqual(moveUp(&state, at: 0.8), .scrollNow)
        XCTAssertTrue(state.isAtBottom)

        // Later it is someone scrolling, e.g. with a tap on the status bar.
        state = scrolledToBottom()
        XCTAssertEqual(moveUp(&state, at: 2), .none)
        XCTAssertFalse(state.isAtBottom)

        // So is any move once the list was touched.
        state = scrolledToBottom()
        _ = state.setUserManipulating(true, now: at(0.3))
        XCTAssertEqual(moveUp(&state, at: 0.4), .none)
        XCTAssertFalse(state.isAtBottom)
    }

    func testNothingLaidOutYetCountsAsBelowFold() {
        XCTAssertTrue(ChatAutoScroll.hasChangesBelowFold(changedIds: ["a"], orderedIds: ["a"], rowBelowFold: [:]))
        XCTAssertFalse(ChatAutoScroll.hasChangesBelowFold(changedIds: [], orderedIds: ["a"], rowBelowFold: [:]))
    }

    // MARK: - Jumping to a quoted message

    func testJumpFromTheBottomIsNotPulledBackWhenRowsAreMeasured() {
        var state = makeAtBottom()
        state.beginJump(now: at(0))
        XCTAssertEqual(state.geometryChanged(contentHeight: 2200, viewportHeight: viewport, distanceFromBottom: 40, now: at(0.1)), .none)
        XCTAssertEqual(state.geometryChanged(contentHeight: 2500, viewportHeight: viewport, distanceFromBottom: 900, now: at(0.2)), .none)
        XCTAssertEqual(state.endJump(now: at(1)), .none)
        XCTAssertFalse(state.isAtBottom)
        XCTAssertFalse(state.hasPendingScroll)
        // A new message leaves the reader at the quoted one for the grace period.
        XCTAssertEqual(state.newInformationBelowFold(now: at(5)), .scrollAt(at(20)))
    }

    func testJumpThatEndsAtTheBottomKeepsFollowingNewMessages() {
        var state = makeAtBottom()
        state.beginJump(now: at(0))
        XCTAssertEqual(state.newInformationBelowFold(now: at(0.5)), .scrollAt(at(20)))
        XCTAssertEqual(state.endJump(now: at(1)), .scrollNow)
        XCTAssertTrue(state.isAtBottom)
    }

    func testTouchingTheListEndsTheJump() {
        var state = makeAtBottom()
        state.beginJump(now: at(0))
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 500, now: at(0.1))
        _ = state.setUserManipulating(true, now: at(0.2))
        XCTAssertFalse(state.jumpInFlight)
        XCTAssertFalse(state.isAtBottom)
        XCTAssertEqual(state.endJump(now: at(1)), .none)
    }
}

private extension ChatAutoScroll {
    func newInformationBelowFoldCopy(now: Date) -> Action {
        var copy = self
        return copy.newInformationBelowFold(now: now)
    }
}
