import XCTest
@testable import Circumvent

final class ChatAutoScrollTests: XCTestCase {
    private let viewport: CGFloat = 600

    /// Starts with geometry reported at the bottom of `content` points of content.
    private func makeAtBottom(content: CGFloat = 2000) -> ChatAutoScroll {
        var state = ChatAutoScroll()
        _ = state.geometryChanged(contentHeight: content, viewportHeight: viewport, distanceFromBottom: 0)
        return state
    }

    func testStartsPinnedAndScrollsOnNewContent() {
        var state = makeAtBottom()
        XCTAssertTrue(state.isPinnedToBottom)
        XCTAssertTrue(state.contentChanged(isNewMessage: true))
        XCTAssertFalse(state.showsJumpToLatest)
    }

    func testContentGrowingBelowFoldWhilePinnedScrolls() {
        var state = makeAtBottom()
        // A new message (or a photo finishing loading) adds 300pt below the fold.
        XCTAssertTrue(state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 300))
        XCTAssertTrue(state.isPinnedToBottom)
    }

    func testSmallGrowthLikeAReactionStillScrolls() {
        var state = makeAtBottom()
        XCTAssertTrue(state.geometryChanged(contentHeight: 2020, viewportHeight: viewport, distanceFromBottom: 20))
    }

    func testOwnScrollDoesNotRetrigger() {
        var state = makeAtBottom()
        _ = state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 300)
        // Offset-only changes while our animation runs: no new requests.
        XCTAssertFalse(state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 150))
        XCTAssertFalse(state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 0))
        XCTAssertTrue(state.isPinnedToBottom)
    }

    func testKeyboardShrinkingViewportKeepsBottomVisible() {
        var state = makeAtBottom()
        // Keyboard appears: viewport shrinks by 300, so 300pt of content is now hidden below.
        XCTAssertTrue(state.geometryChanged(contentHeight: 2000, viewportHeight: 300, distanceFromBottom: 300))
        // Composer grows by a line.
        XCTAssertTrue(state.geometryChanged(contentHeight: 2000, viewportHeight: 280, distanceFromBottom: 20))
    }

    func testNoScrollWhileUserManipulatingThenScrollsOnRelease() {
        var state = makeAtBottom()
        XCTAssertFalse(state.setUserManipulating(true))
        XCTAssertFalse(state.contentChanged(isNewMessage: true))
        XCTAssertFalse(state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 300))
        XCTAssertTrue(state.hasPendingScroll)
        // User lets go while still at the bottom of what they were looking at.
        XCTAssertTrue(state.setUserManipulating(false))
        XCTAssertFalse(state.hasPendingScroll)
    }

    func testUserScrollingUpUnpinsAndIsNotYanked() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        XCTAssertFalse(state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 400))
        XCTAssertFalse(state.isPinnedToBottom)
        XCTAssertFalse(state.setUserManipulating(false))

        // New message arrives while reading history: no scroll, show jump control.
        XCTAssertFalse(state.contentChanged(isNewMessage: true))
        XCTAssertFalse(state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 700))
        XCTAssertTrue(state.showsJumpToLatest)
    }

    func testReactionWhileScrolledUpDoesNotShowJumpControl() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 400)
        _ = state.setUserManipulating(false)
        XCTAssertFalse(state.contentChanged(isNewMessage: false))
        XCTAssertFalse(state.showsJumpToLatest)
    }

    func testReturningToBottomResumesAutoScroll() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 400)
        _ = state.setUserManipulating(false)
        _ = state.contentChanged(isNewMessage: true)

        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 40)
        XCTAssertTrue(state.isPinnedToBottom)
        XCTAssertFalse(state.showsJumpToLatest)
        // Released 40pt from the bottom (within threshold): settle at the very bottom.
        XCTAssertTrue(state.setUserManipulating(false))
        XCTAssertTrue(state.contentChanged(isNewMessage: true))
    }

    func testContentGrowthDuringDragDoesNotUnpin() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        // Message lands mid-touch: size change, not the user scrolling away.
        _ = state.geometryChanged(contentHeight: 2300, viewportHeight: viewport, distanceFromBottom: 300)
        XCTAssertTrue(state.isPinnedToBottom)
        XCTAssertTrue(state.setUserManipulating(false))
    }

    func testOlderMessagesAddedAboveWhileScrolledUpDoNotScroll() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 1400)
        _ = state.setUserManipulating(false)
        // History paged in above: content taller, user position kept.
        XCTAssertFalse(state.geometryChanged(contentHeight: 3000, viewportHeight: viewport, distanceFromBottom: 1400))
        XCTAssertFalse(state.contentChanged(isNewMessage: false))
    }

    func testJumpToLatestRepins() {
        var state = makeAtBottom()
        _ = state.setUserManipulating(true)
        _ = state.geometryChanged(contentHeight: 2000, viewportHeight: viewport, distanceFromBottom: 400)
        _ = state.setUserManipulating(false)
        _ = state.contentChanged(isNewMessage: true)
        state.jumpToLatest()
        XCTAssertTrue(state.isPinnedToBottom)
        XCTAssertFalse(state.showsJumpToLatest)
    }
}
