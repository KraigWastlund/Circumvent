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

    // MARK: Unread badge

    /// Stands in for Firestore.
    private final class Listeners {
        var active: [String: (start: Date?, onCount: (Int?) -> Void)] = [:]
        var started = 0

        func listen(chatId: String, start: Date?, onCount: @escaping (Int?) -> Void) -> () -> Void {
            started += 1
            active[chatId] = (start, onCount)
            return { [weak self] in self?.active[chatId] = nil }
        }
    }

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    func testCountsOnlyWhileAPinnedChatIsUnread() {
        let listeners = Listeners()
        let unread = PinnedUnreadCounts(listen: listeners.listen)
        var a = chat("a")
        a.lastReadAt["alice"] = at(40)
        var read = chat("read")
        read.lastReadAt["alice"] = at(60)
        func update() { unread.update(pinned: [a, read], currentUid: "alice") }

        update()
        XCTAssertEqual(Array(listeners.active.keys), ["a"])
        XCTAssertEqual(listeners.active["a"]?.start, at(40))
        XCTAssertEqual(unread.counts, [:])
        listeners.active["a"]?.onCount(2)
        XCTAssertEqual(unread.counts, ["a": 2])

        // Another message: the same listener goes on.
        a.lastMessageAt = at(55)
        update()
        XCTAssertEqual(listeners.started, 1)
        listeners.active["a"]?.onCount(3)
        XCTAssertEqual(unread.counts, ["a": 3])

        let late = listeners.active["a"]?.onCount
        a.lastReadAt["alice"] = at(56)
        update()
        XCTAssertTrue(listeners.active.isEmpty)
        late?(4)
        XCTAssertEqual(unread.counts, [:])

        // Marked as unread: counts from when it was read, so nothing is new.
        a.markedUnreadAt["alice"] = at(70)
        update()
        XCTAssertEqual(listeners.active["a"]?.start, at(56))
        late?(4)
        XCTAssertEqual(unread.counts, [:])
        listeners.active["a"]?.onCount(0)
        XCTAssertEqual(PinnedUnreadBadge(isUnread: true, count: unread.counts["a"]), .dot)

        // Unpinned.
        unread.update(pinned: [], currentUid: "alice")
        XCTAssertTrue(listeners.active.isEmpty)
        XCTAssertEqual(unread.counts, [:])
    }

    func testCountsAgainAfterAFailureAndStopsOnSignOut() {
        let listeners = Listeners()
        let unread = PinnedUnreadCounts(listen: listeners.listen)
        unread.update(pinned: [chat("a"), chat("b")], currentUid: "alice")
        XCTAssertNil(listeners.active["a"]?.start, "Never read: every message is new")
        listeners.active["a"]?.onCount(5)
        listeners.active["a"]?.onCount(nil)
        XCTAssertEqual(unread.counts, [:])
        XCTAssertEqual(Array(listeners.active.keys), ["b"])
        unread.update(pinned: [chat("a"), chat("b")], currentUid: "alice")
        XCTAssertEqual(listeners.started, 3)
        listeners.active["a"]?.onCount(5)
        unread.stopAll()
        XCTAssertTrue(listeners.active.isEmpty)
        XCTAssertEqual(unread.counts, [:])
    }

    func testCountsFromTheLastReadOrDeletion() {
        var a = chat("a")
        XCTAssertNil(ReadReceiptLogic.unreadStart(chat: a, currentUid: "alice"))
        a.lastReadAt = ["alice": at(20), "bob": at(50)]
        XCTAssertEqual(ReadReceiptLogic.unreadStart(chat: a, currentUid: "alice"), at(20))
        a.hiddenAt["alice"] = at(30)
        XCTAssertEqual(ReadReceiptLogic.unreadStart(chat: a, currentUid: "alice"), at(30))
        XCTAssertTrue(ReadReceiptLogic.canBeUnread(senderId: "bob", type: .image, currentUid: "alice"))
        XCTAssertFalse(ReadReceiptLogic.canBeUnread(senderId: "alice", type: .text, currentUid: "alice"))
        XCTAssertFalse(ReadReceiptLogic.canBeUnread(senderId: "bob", type: .memberAdded, currentUid: "alice"))
    }

    func testBadgeShowsTheNumberOrADot() {
        func badge(_ count: Int?) -> PinnedUnreadBadge? { PinnedUnreadBadge(isUnread: true, count: count) }
        XCTAssertNil(PinnedUnreadBadge(isUnread: false, count: 3))
        XCTAssertEqual(badge(nil), .dot)
        XCTAssertEqual(badge(0), .dot)
        XCTAssertNil(badge(0)?.text)
        XCTAssertEqual([1, 99, 100].map { badge($0)?.text }, ["1", "99", "99+"])
        XCTAssertEqual([0, 1, 2, 100].map { badge($0)?.spokenText }, [
            "Unread", "1 unread message", "2 unread messages", "99+ unread messages"
        ])
    }

    @MainActor
    func testBadgeFitsInTheTileInEveryLayout() throws {
        for width in [320, 360, 440] as [CGFloat] {
            for columns in PinnedChats.columnChoices {
                let column = width / CGFloat(columns)
                let metrics = PinnedTileMetrics(columnWidth: column)
                XCTAssertLessThanOrEqual(metrics.badgeOverhang, PinnedTileMetrics.padding)
                XCTAssertLessThanOrEqual(metrics.badgeOverhang, (column - metrics.avatarSize) / 2)
                let size = try XCTUnwrap(ImageRenderer(
                    content: PinnedUnreadBadgeView(badge: .count(100), metrics: metrics)
                ).uiImage).size
                XCTAssertLessThan(size.width, metrics.avatarSize * 0.85)
            }
        }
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
