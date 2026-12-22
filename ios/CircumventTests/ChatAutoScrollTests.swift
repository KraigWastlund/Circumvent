import XCTest
@testable import Circumvent

final class ChatAutoScrollTests: XCTestCase {
    private let viewport: CGFloat = 600

    private struct Row: Identifiable, Equatable {
        let id: String
        var text: String
    }

    private func makeAtBottom(content: CGFloat = 2000) -> ChatAutoScroll {
        var state = ChatAutoScroll()
        _ = state.geometryChanged(contentHeight: content, viewportHeight: viewport, distanceFromBottom: 0)
        return state
    }

    /// User scrolled up to read history and let go.
    private func makeScrolledUp() -> ChatAutoScroll {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1000)
        _ = state.setUserManipulating(false)
        return state
    }

    // MARK: - Scroll decisions

    func testNewInformationBelowFoldScrollsWhenNotTouching() {
        var state = makeAtBottom()
        XCTAssertTrue(state.newInformationBelowFold())
    }

    func testScrolledUpUserNotTouchingIsScrolledDownOnNewInformation() {
        var state = makeScrolledUp()
        XCTAssertTrue(state.newInformationBelowFold())
    }

    func testNoScrollWhileTouchingThenScrollsOnRelease() {
        var state = makeAtBottom()
        XCTAssertFalse(state.setUserManipulating(true))
        XCTAssertFalse(state.newInformationBelowFold())
        XCTAssertTrue(state.hasPendingScroll)
        XCTAssertTrue(state.setUserManipulating(false))
        XCTAssertFalse(state.hasPendingScroll)
    }

    func testHeldBackScrollRunsOnReleaseEvenFarFromBottom() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1200)
        XCTAssertFalse(state.newInformationBelowFold())
        XCTAssertTrue(state.setUserManipulating(false))
    }

    func testReleaseWithoutNewInformationDoesNotScroll() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1200)
        XCTAssertFalse(state.setUserManipulating(false))
    }

    func testContentSettlingAtBottomScrolls() {
        var state = makeAtBottom()
        // e.g. the last photo finished loading and grew by 300pt.
        XCTAssertTrue(state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 300))
    }

    func testOffsetOnlyChangesNeverScroll() {
        var state = makeAtBottom()
        XCTAssertFalse(state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 50))
        XCTAssertFalse(state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 500))
    }

    func testKeyboardKeepsBottomVisibleWhenAtBottom() {
        var state = makeAtBottom()
        XCTAssertTrue(state.geometryChanged(contentHeight: 2000, viewportHeight: 300, distanceFromBottom: 300))
        // Composer grows by a line.
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: 300, distanceFromBottom: 0)
        XCTAssertTrue(state.geometryChanged(contentHeight: 2000, viewportHeight: 280, distanceFromBottom: 20))
    }

    func testOlderHistoryGrowingContentWhileScrolledUpDoesNotScroll() {
        var state = makeScrolledUp()
        XCTAssertFalse(state.geometryChanged(contentHeight: 3000, viewportHeight: viewport, distanceFromBottom: 1000))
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

    func testNothingLaidOutYetCountsAsBelowFold() {
        XCTAssertTrue(ChatAutoScroll.hasChangesBelowFold(changedIds: ["a"], orderedIds: ["a"], rowBelowFold: [:]))
        XCTAssertFalse(ChatAutoScroll.hasChangesBelowFold(changedIds: [], orderedIds: ["a"], rowBelowFold: [:]))
    }
}
