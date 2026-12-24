import FirebaseFirestore
import XCTest
@testable import Circumvent

final class SharedListTests: XCTestCase {
    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    func testOpenItemsComeFirstThenCheckedOffOnes() {
        let items = SharedListItem.displayOrder([
            SharedListItem(id: "done early", text: "a", createdAt: date(9), isDone: true, doneBy: "bob", doneAt: date(10)),
            SharedListItem(id: "old", text: "b", createdAt: date(1)),
            SharedListItem(id: "done late", text: "c", createdAt: date(2), isDone: true, doneBy: "bob", doneAt: date(11)),
            SharedListItem(id: "new", text: "d", createdAt: date(3))
        ])
        XCTAssertEqual(items.map(\.id), ["new", "old", "done late", "done early"])
    }

    func testSameTimeKeepsAStableOrder() {
        let a = SharedListItem(id: "a", text: "a", createdAt: date(1))
        let b = SharedListItem(id: "b", text: "b", createdAt: date(1))
        XCTAssertEqual(SharedListItem.displayOrder([a, b]), SharedListItem.displayOrder([b, a]))
    }

    func testListsAreNewestFirst() {
        let lists = SharedList.newestFirst([
            SharedList(id: "old", title: "Groceries", createdAt: date(1)),
            SharedList(id: "new", title: "Packing", createdAt: date(2))
        ])
        XCTAssertEqual(lists.map(\.id), ["new", "old"])
    }

    func testEntryIsTrimmedAndCutToTheLimit() {
        XCTAssertEqual(SharedList.entry("  Milk \n", limit: 80), "Milk")
        XCTAssertNil(SharedList.entry(" \n ", limit: 80))
        XCTAssertEqual(SharedList.entry("abcdef", limit: 4), "abcd")
        // An emoji is never cut in half.
        XCTAssertEqual(SharedList.entry("abc🥕", limit: 4), "abc")
    }

    func testReadsAnItem() {
        let open = SharedListItem(id: "i", data: [
            "text": "Milk", "addedBy": "alice", "createdAt": Timestamp(date: date(1)), "done": false
        ])
        XCTAssertEqual(open, SharedListItem(id: "i", text: "Milk", createdAt: date(1)))

        let done = SharedListItem(id: "i", data: [
            "text": "Milk", "addedBy": "alice", "createdAt": Timestamp(date: date(1)),
            "done": true, "doneBy": "bob", "doneAt": Timestamp(date: date(2))
        ])
        XCTAssertEqual(done?.isDone, true)
        XCTAssertEqual(done?.doneBy, "bob")
        XCTAssertEqual(done?.doneAt, date(2))
    }

    func testIncompleteDocumentsAreSkipped() {
        XCTAssertNil(SharedListItem(id: "i", data: ["done": true]))
        XCTAssertNil(SharedList(id: "l", data: ["title": "Groceries"]))
    }

    func testEmptyCacheIsNotAnEmptyList() {
        XCTAssertEqual(SharedListContent<SharedList>([], isFromCache: true), .waitingForServer)
        XCTAssertEqual(SharedListContent<SharedList>([], isFromCache: false), .loaded([]))
        let list = SharedList(id: "l", title: "Groceries", createdAt: date(1))
        XCTAssertEqual(SharedListContent([list], isFromCache: true), .loaded([list]))
    }
}
