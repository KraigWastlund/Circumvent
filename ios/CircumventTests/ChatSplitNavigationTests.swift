import XCTest
@testable import Circumvent

final class ChatSplitNavigationTests: XCTestCase {
    func testGoingBackToTheListClosesTheChatOnlyInNarrowWindows() {
        XCTAssertNil(ChatSplitNavigation.selection(afterShowingList: "a", isNarrow: true))
        XCTAssertEqual(ChatSplitNavigation.selection(afterShowingList: "a", isNarrow: false), "a")
    }

    func testChatThatLeavesTheListCloses() {
        XCTAssertNil(ChatSplitNavigation.selection("a", afterListChangedFrom: ["a", "b"], to: ["b"]))
    }

    func testChatStaysOpenWhenTheListReordersOrOthersLeave() {
        XCTAssertEqual(ChatSplitNavigation.selection("a", afterListChangedFrom: ["a", "b"], to: ["b", "a"]), "a")
        XCTAssertEqual(ChatSplitNavigation.selection("a", afterListChangedFrom: ["a", "b"], to: ["a"]), "a")
    }

    func testChatNotInTheListYetStaysOpen() {
        XCTAssertEqual(ChatSplitNavigation.selection("new", afterListChangedFrom: [], to: ["b"]), "new")
        XCTAssertEqual(ChatSplitNavigation.selection("new", afterListChangedFrom: ["b"], to: ["b", "c"]), "new")
        XCTAssertNil(ChatSplitNavigation.selection(nil, afterListChangedFrom: ["b"], to: []))
    }
}
