import SwiftUI
import XCTest
@testable import Circumvent

final class PinnedChatsTests: XCTestCase {
    private func chat(_ id: String) -> Chat {
        let date = Date(timeIntervalSince1970: 50)
        return Chat(
            id: id, memberIds: ["alice", "bob"], isGroup: false, title: nil,
            createdBy: "alice", createdAt: date, updatedAt: date,
            lastMessageText: "Hi", lastMessageSenderId: "bob", lastMessageAt: date
        )
    }

    /// The same document as on Android.
    func testReadsTheSharedDocument() {
        XCTAssertEqual(FirestoreMapper.pinnedChats([:]), PinnedChats(chatIds: [], columns: 4))
        XCTAssertEqual(
            FirestoreMapper.pinnedChats(["pinnedChatIds": ["b", "a", "b", "", 7] as [Any], "pinnedColumns": NSNumber(value: 5)]),
            PinnedChats(chatIds: ["b", "a"], columns: 5)
        )
        XCTAssertEqual(FirestoreMapper.pinnedChats(["pinnedColumns": 9]).columns, 4)
    }

    func testPinnedChatsAreInTheGridOnly() {
        let pins = PinnedChats(chatIds: ["d", "left", "a"])
        let listed = ["a", "b", "d"].map(chat)
        XCTAssertEqual(pins.pinned(in: listed).map(\.id), ["d", "a"])
        XCTAssertEqual(pins.unpinned(in: listed).map(\.id), ["b"])
    }

    func testPinsAtTheEndOnceWithoutAMaximum() {
        var pins = PinnedChats()
        for index in 0..<500 { pins.setPinned(true, chatId: "c\(index)") }
        pins.setPinned(true, chatId: "c0")
        XCTAssertEqual(pins.chatIds.count, 500)
        XCTAssertEqual(pins.chatIds.last, "c499")
        pins.setPinned(false, chatId: "c0")
        XCTAssertEqual(pins.chatIds.first, "c1")
    }

    func testANewOrderKeepsPinsThatAreNotShown() {
        func reordered(_ shown: [String]) -> [String] {
            var pins = PinnedChats(chatIds: ["d", "left", "c", "a"], columns: 3)
            pins.reorder(shown)
            XCTAssertEqual(pins.columns, 3)
            return pins.chatIds
        }
        XCTAssertEqual(reordered(["a", "d"]), ["a", "left", "c", "d"])
        XCTAssertEqual(reordered(["d", "a"]), ["d", "left", "c", "a"])
        // Unpinned on another device just now.
        XCTAssertEqual(reordered(["a", "gone", "d"]), ["a", "left", "c", "d"])
    }

    func testMovesOverTheOthers() {
        XCTAssertEqual(["a", "b", "c"].moved(from: 0, to: 2), ["b", "c", "a"])
        XCTAssertEqual(["a", "b", "c"].moved(from: 2, to: 0), ["c", "a", "b"])
    }

    func testIsKeptOnThisDevicePerPerson() throws {
        let name = "PinnedChatsTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PinnedChatsStore(defaults: defaults)
        let pins = PinnedChats(chatIds: ["b", "a"], columns: 5)
        store.save(pins, uid: "alice")
        XCTAssertEqual(store.load(uid: "alice"), pins)
        XCTAssertNil(store.load(uid: "bob"))
        store.removeAll()
        XCTAssertNil(store.load(uid: "alice"))
    }

    func testTilesScaleWithTheColumns() {
        XCTAssertEqual([3, 4, 5].map { PinnedTileMetrics(columnWidth: 360 / $0).avatarSize }, [86, 65, 52])
        XCTAssertEqual(PinnedTileMetrics(columnWidth: 300).avatarSize, 96)
        func height(_ count: Int, _ typeSize: DynamicTypeSize = .large) -> CGFloat {
            PinnedTileMetrics.gridHeight(width: 360, count: count, columns: 4, typeSize: typeSize)
        }
        XCTAssertEqual(height(4), height(1))
        XCTAssertEqual(height(5), height(1) * 2)
        XCTAssertGreaterThan(height(1, .xxxLarge), height(1))
        XCTAssertEqual(height(1, .accessibility5), height(1, .xxxLarge))
    }

    func testScrollsOnlyNearAnEdgeAndNotPastTheGrid() {
        func step(_ finger: CGFloat, grid: ClosedRange<CGFloat> = 0...2000) -> CGFloat {
            PinnedEdgeScroll.step(finger: finger, visible: 500...1100, grid: grid)
        }
        XCTAssertEqual(step(800), 0)
        XCTAssertEqual(step(500), -10)
        XCTAssertEqual(step(1100), 10)
        XCTAssertEqual(step(1070), 5)
        XCTAssertEqual(step(500, grid: 497...2000), -3)
        XCTAssertEqual(step(1100, grid: 0...900), 0)
    }
}
