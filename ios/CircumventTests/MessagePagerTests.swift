import FirebaseFirestore
import SwiftUI
import XCTest
@testable import Circumvent

/// Stands in for Firestore: listeners on ranges of one chat's messages.
private final class FakeChat {
    private struct Listener {
        let range: MessageRange
        let onChange: (MessagePageSnapshot) -> Void
    }

    /// Message number -> text. The number is also the time it was sent.
    private(set) var texts: [Int: String]
    /// Answer new listeners from the local copy only, until `confirm()`.
    var isOffline = false
    /// What the local copy has while offline; nil means everything.
    var localNumbers: Set<Int>?
    private var listeners: [Int: Listener] = [:]
    private var nextId = 0
    private(set) var documentsRead = 0

    init(count: Int) {
        texts = Dictionary(uniqueKeysWithValues: (0..<count).map { ($0, "\($0)") })
    }

    var ranges: [MessageRange] { listeners.keys.sorted().map { listeners[$0]!.range } }

    func listen(_ range: MessageRange, _ onChange: @escaping (MessagePageSnapshot) -> Void) -> () -> Void {
        nextId += 1
        let id = nextId
        listeners[id] = Listener(range: range, onChange: onChange)
        send(to: id)
        return { self.listeners[id] = nil }
    }

    func set(_ number: Int, _ text: String) {
        texts[number] = text
        sendAll()
    }

    func confirm() {
        isOffline = false
        sendAll()
    }

    private func sendAll() {
        for id in listeners.keys.sorted() { send(to: id) }
    }

    private func send(to id: Int) {
        guard let listener = listeners[id] else { return }
        var numbers = texts.keys.sorted()
        if isOffline, let localNumbers { numbers = numbers.filter(localNumbers.contains) }
        switch listener.range {
        case .newest(let limit): numbers = numbers.suffix(limit)
        case .from(let cursor): numbers = numbers.filter { $0 >= Int(cursor.id)! }
        case .before(let cursor, let limit): numbers = numbers.filter { $0 < Int(cursor.id)! }.suffix(limit)
        }
        documentsRead += numbers.count
        listener.onChange(MessagePageSnapshot(
            messages: numbers.map { number in
                Message(
                    id: "\(number)", chatId: "c", senderId: "u", type: .text, text: texts[number],
                    createdAt: Date(timeIntervalSince1970: Double(number))
                )
            },
            documentCount: numbers.count,
            oldest: numbers.first.map { MessageCursor(id: "\($0)", createdAt: Timestamp(seconds: Int64($0), nanoseconds: 0)) },
            isFromCache: isOffline
        ))
    }
}

@MainActor
final class MessagePagerTests: XCTestCase {
    private var shown: [Message] = []
    private var hasOlder = false
    private var canInsert = true

    private var numbers: [Int] { shown.map { Int($0.id)! } }

    private func makePager(_ chat: FakeChat, fallback: TimeInterval = 60) -> MessagePager {
        let pager = MessagePager(newestPageSize: 5, olderPageSize: 10, cacheFallbackDelay: fallback, listen: chat.listen)
        start(pager)
        return pager
    }

    private func start(_ pager: MessagePager) {
        pager.start(canInsertOlder: { self.canInsert }) { messages, hasOlder in
            self.shown = messages
            self.hasOlder = hasOlder
        }
    }

    func testOpeningReadsOnlyTheNewestMessages() {
        let chat = FakeChat(count: 1500)
        let pager = makePager(chat)
        XCTAssertEqual(numbers, Array(1495..<1500))
        XCTAssertTrue(hasOlder)
        XCTAssertEqual(chat.documentsRead, 5)
        _ = pager
    }

    func testLoadsOlderPagesUntilTheBeginning() {
        let chat = FakeChat(count: 28)
        let pager = makePager(chat)
        pager.loadOlder()
        XCTAssertEqual(numbers, Array(13..<28))
        pager.loadOlder()
        XCTAssertEqual(numbers, Array(3..<28))
        XCTAssertTrue(hasOlder)
        pager.loadOlder()
        XCTAssertEqual(numbers, Array(0..<28))
        XCTAssertFalse(hasOlder)
        pager.loadOlder()
        XCTAssertEqual(chat.ranges.count, 4)
    }

    func testShortAndEmptyChatsHaveNothingOlder() {
        let empty = makePager(FakeChat(count: 0))
        XCTAssertFalse(hasOlder)
        let chat = FakeChat(count: 3)
        let pager = makePager(chat)
        XCTAssertFalse(hasOlder)
        // Growing past a page doesn't mean there is something older.
        for number in 3..<9 { chat.set(number, "new") }
        XCTAssertEqual(numbers, Array(0..<9))
        XCTAssertFalse(hasOlder)
        _ = (empty, pager)
    }

    func testNewMessagesKeepEveryLoadedMessage() {
        let chat = FakeChat(count: 30)
        let pager = makePager(chat)
        for number in 30..<42 { chat.set(number, "new") }
        XCTAssertEqual(numbers, Array(25..<42))
        pager.loadOlder()
        XCTAssertEqual(numbers, Array(15..<42))
        chat.set(42, "new")
        XCTAssertEqual(numbers, Array(15..<43))
    }

    func testChangesShowOnEveryLoadedPage() {
        let chat = FakeChat(count: 30)
        let pager = makePager(chat)
        pager.loadOlder()
        for number in 30..<37 { chat.set(number, "new") }
        for number in [15, 24, 25, 36] {
            chat.set(number, "edited")
            XCTAssertEqual(shown.first { $0.id == "\(number)" }?.text, "edited")
        }
        XCTAssertEqual(numbers, Array(15..<37))
    }

    func testPageIsHeldWhileScrolling() {
        let chat = FakeChat(count: 30)
        let pager = makePager(chat)
        canInsert = false
        pager.loadOlder()
        chat.set(30, "new")
        XCTAssertEqual(numbers, Array(25..<31))
        XCTAssertTrue(pager.isLoadingOlder)
        pager.insertHeldPage()
        XCTAssertEqual(numbers, Array(25..<31))
        canInsert = true
        pager.insertHeldPage()
        XCTAssertEqual(numbers, Array(15..<31))
    }

    func testOldLocalCopyIsReplacedByTheNewestMessages() {
        let chat = FakeChat(count: 100)
        chat.isOffline = true
        chat.localNumbers = Set(0..<20)
        let pager = makePager(chat)
        XCTAssertEqual(numbers, Array(15..<20))
        chat.confirm()
        XCTAssertEqual(numbers, Array(95..<100))
        _ = pager
    }

    func testReconnectingAfterReadingOfflineLeavesNoGap() {
        let chat = FakeChat(count: 60)
        chat.isOffline = true
        chat.localNumbers = Set(0..<10).union(20..<40)
        let pager = makePager(chat)
        pager.loadOlder()
        pager.loadOlder()
        XCTAssertEqual(numbers, Array(5..<10) + Array(20..<40))
        chat.confirm()
        XCTAssertEqual(numbers, Array(numbers[0]..<60))
        XCTAssertTrue(hasOlder)
    }

    func testOlderPageWaitsForTheServerThenUsesTheLocalCopy() async throws {
        let chat = FakeChat(count: 30)
        let pager = makePager(chat, fallback: 0.05)
        chat.isOffline = true
        pager.loadOlder()
        XCTAssertEqual(numbers, Array(25..<30))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(numbers, Array(15..<30))
    }

    /// Firestore raises an exception for a query it doesn't accept.
    func testFirestoreAcceptsEveryRange() {
        let cursor = MessageCursor(id: "m1", createdAt: Timestamp(seconds: 1, nanoseconds: 5000))
        let repository = ChatRepository()
        for range in [.newest(limit: 50), .from(cursor), .before(cursor, limit: 100)] as [MessageRange] {
            _ = repository.messagesQuery(chatId: "c", range: range)
        }
    }

    func testStoppingAndStartingKeepsTheLoadedPages() {
        let chat = FakeChat(count: 30)
        let pager = makePager(chat)
        pager.loadOlder()
        pager.stop()
        XCTAssertTrue(chat.ranges.isEmpty)
        for number in 30..<50 { chat.set(number, "new") }
        start(pager)
        XCTAssertEqual(numbers, Array(15..<50))
    }
}

/// Older rows added above must not move what is on screen.
@MainActor
final class ChatKeepPlaceTests: XCTestCase {
    func testPlaceIsTheFirstWholeRow() throws {
        let frames = [
            "above": CGRect(x: 0, y: -90, width: 1, height: 80),
            "cut": CGRect(x: 0, y: -10, width: 1, height: 60),
            "whole": CGRect(x: 0, y: 50, width: 1, height: 100),
            "next": CGRect(x: 0, y: 150, width: 1, height: 100)
        ]
        let place = try XCTUnwrap(ChatAutoScroll.placeToKeep(rowFrames: frames, viewportHeight: 600))
        XCTAssertEqual(place.id, "whole")
        XCTAssertEqual(place.anchor.y, 0.1, accuracy: 0.0001)
        XCTAssertNil(ChatAutoScroll.placeToKeep(rowFrames: [:], viewportHeight: 600))
    }

    func testOlderRowsAreRecognized() {
        struct Row: Identifiable { let id: Int }
        let rows = { (ids: ClosedRange<Int>) in ids.map(Row.init) }
        XCTAssertTrue(ChatAutoScroll.hasOlderRowsAdded(old: rows(5...9), new: rows(1...9)))
        XCTAssertFalse(ChatAutoScroll.hasOlderRowsAdded(old: rows(5...9), new: rows(5...10)))
        XCTAssertFalse(ChatAutoScroll.hasOlderRowsAdded(old: rows(5...9), new: rows(20...25)))
        XCTAssertFalse(ChatAutoScroll.hasOlderRowsAdded(old: [], new: rows(5...9)))
    }

    func testLoadsOlderOnlyNearTheTopAfterScrollingUp() {
        var state = ChatAutoScroll()
        let now = Date()
        _ = state.geometryChanged(contentHeight: 3000, viewportHeight: 600, distanceFromBottom: 2400, now: now)
        // Just opened and not at the bottom yet.
        XCTAssertFalse(state.shouldLoadOlder(contentMinY: 0))
        _ = state.geometryChanged(contentHeight: 3000, viewportHeight: 600, distanceFromBottom: 0, now: now)
        _ = state.setUserManipulating(true, now: now)
        _ = state.geometryChanged(contentHeight: 3000, viewportHeight: 600, distanceFromBottom: 600, now: now)
        XCTAssertFalse(state.shouldLoadOlder(contentMinY: -1800))
        _ = state.geometryChanged(contentHeight: 3000, viewportHeight: 600, distanceFromBottom: 1300, now: now)
        XCTAssertTrue(state.shouldLoadOlder(contentMinY: -1100))
    }

    func testLoadsOlderWhenTheScreenIsNotFull() {
        var state = ChatAutoScroll()
        _ = state.geometryChanged(contentHeight: 300, viewportHeight: 600, distanceFromBottom: -300, now: Date())
        XCTAssertTrue(state.shouldLoadOlder(contentMinY: 0))
    }

    func testVisibleRowsStayPutWhenOlderRowsAreAdded() async throws {
        for offset in [0, 300, 1200] as [CGFloat] {
            try await checkRowsStayPut(offset: offset, rowHeight: { CGFloat(30 + (abs($0) * 37) % 170) })
        }
    }

    func testRowsTallerThanTheScreenStayPut() async throws {
        try await checkRowsStayPut(offset: 1300, rowHeight: { CGFloat(1000 + abs($0) % 3 * 150) })
    }

    private func checkRowsStayPut(offset: CGFloat, rowHeight: @escaping (Int) -> CGFloat) async throws {
        let model = PlaceModel(rowHeight: rowHeight)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: PlaceView(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        let scrollView = try XCTUnwrap(Self.scrollView(in: window))
        // Like a person: from the bottom up.
        for _ in 0..<3 {
            scrollView.contentOffset.y = scrollView.contentSize.height - scrollView.bounds.height
            try await Task.sleep(for: .milliseconds(50))
        }
        while scrollView.contentOffset.y > offset {
            scrollView.contentOffset.y = max(offset, scrollView.contentOffset.y - 400)
            try await Task.sleep(for: .milliseconds(8))
        }
        try await Task.sleep(for: .milliseconds(100))

        for page in 1...3 {
            let before = model.tracker.rowFrames.filter { $0.value.maxY > 0 && $0.value.minY < model.tracker.viewportHeight }
            XCTAssertFalse(before.isEmpty)
            let sampler = FrameSampler {
                before.map { id, frame in model.tracker.rowFrames[id].map { abs($0.minY - frame.minY) } ?? .infinity }.max() ?? .infinity
            }
            model.rows = PlaceRow.rows((-50 * page)..<(-50 * (page - 1))) + model.rows
            if page == 3 { model.hasOlder = false }
            try await Task.sleep(for: .milliseconds(300))
            sampler.stop()
            // iOS 26 can be off for a frame before the correction; it has to be right after that.
            let settled = sampler.samples.dropFirst(3)
            XCTAssertGreaterThan(settled.count, 3)
            XCTAssertLessThanOrEqual(settled.max() ?? .infinity, 1.5, "offset \(offset), page \(page): \(sampler.samples)")
        }
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        (view as? UIScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
}

private struct PlaceRow: Identifiable, Equatable {
    let number: Int
    var id: String { "\(number)" }

    static func rows(_ numbers: Range<Int>) -> [PlaceRow] { numbers.map(PlaceRow.init) }
}

@MainActor
private final class PlaceModel: ObservableObject {
    @Published var rows = PlaceRow.rows(0..<50)
    @Published var hasOlder = true
    let rowHeight: (Int) -> CGFloat
    let tracker = ChatAutoScrollTracker()

    init(rowHeight: @escaping (Int) -> CGFloat) { self.rowHeight = rowHeight }
}

/// Same structure as the message list in `ChatThreadView`, with one message per segment.
private struct PlaceView: View {
    @ObservedObject var model: PlaceModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if model.hasOlder { ProgressView().padding(.vertical, 12) }
                        ForEach(model.rows) { row in
                            Text(row.id)
                                .frame(height: model.rowHeight(row.number))
                                .id(row.id)
                                .onDisappear { model.tracker.rowFrames[row.id] = nil }
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("scroll")) } action: {
                                    model.tracker.rowFrames[row.id] = $0
                                }
                        }
                    }
                    Color.clear.frame(height: 1)
                }
            }
            .coordinateSpace(name: "scroll")
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.tracker.viewportHeight = $0 }
            .onChange(of: model.rows) { _, _ in
                model.tracker.keepPlace(proxy)
            }
        }
    }
}

/// Measures on every display frame, to catch a visible jump.
@MainActor
private final class FrameSampler: NSObject {
    private(set) var samples: [CGFloat] = []
    private let measure: () -> CGFloat
    private var link: CADisplayLink?

    init(measure: @escaping () -> CGFloat) {
        self.measure = measure
        super.init()
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    func stop() { link?.invalidate() }

    @objc private func tick() { samples.append(measure()) }
}
