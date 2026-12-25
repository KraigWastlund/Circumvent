import FirebaseFirestore
import SwiftUI
import XCTest
@testable import Circumvent

/// Stands in for Firestore: listeners on ranges of one chat's messages, by the second they were sent.
final class FakeSurpriseChat {
    static let sentence = "Please bring a blue umbrella to the picnic! #picnic2026"
    static let sentenceHash: UInt64 = 6_286_961_137_441_656_010

    private struct Listener {
        let range: MessageRange
        let onChange: (MessagePageSnapshot) -> Void
    }

    private(set) var messages: [Message] = []
    /// Answer from the local copy only, until `confirm()`.
    var isOffline = false
    /// What the local copy misses while offline.
    var missingIds: Set<String> = []
    /// Every range that was ever listened to.
    private(set) var ranges: [MessageRange] = []
    private var listeners: [Int: Listener] = [:]

    var listenerCount: Int { listeners.count }

    func listen(_ range: MessageRange, _ onChange: @escaping (MessagePageSnapshot) -> Void) -> () -> Void {
        ranges.append(range)
        let id = ranges.count
        listeners[id] = Listener(range: range, onChange: onChange)
        send(to: id)
        return { self.listeners[id] = nil }
    }

    func add(_ id: String, at time: Int64, _ text: String? = "Hello", from senderId: String = "ann") {
        messages.append(Message(
            id: id, chatId: "c", senderId: senderId, type: .text, text: text,
            createdAt: Date(timeIntervalSince1970: TimeInterval(time))
        ))
        messages.sort { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        sendAll()
    }

    func change(_ id: String, _ change: (inout Message) -> Void) {
        change(&messages[messages.firstIndex { $0.id == id }!])
        sendAll()
    }

    func confirm() {
        isOffline = false
        sendAll()
    }

    func sendAll() {
        for id in listeners.keys.sorted() { send(to: id) }
    }

    private func send(to id: Int) {
        guard let listener = listeners[id] else { return }
        var known = messages
        if isOffline { known.removeAll { missingIds.contains($0.id) } }
        switch listener.range {
        case .newest(let limit): known = known.suffix(limit)
        case .from(let first): known.removeAll { Self.isBefore($0, first) }
        case .before(let end, let limit): known = known.filter { Self.isBefore($0, end) }.suffix(limit)
        }
        listener.onChange(MessagePageSnapshot(
            messages: known,
            documentCount: known.count,
            oldest: known.first.map { MessageCursor(id: $0.id, createdAt: Timestamp(date: $0.createdAt)) },
            isFromCache: isOffline
        ))
    }

    private static func isBefore(_ message: Message, _ cursor: MessageCursor) -> Bool {
        (message.createdAt, message.id) < (cursor.createdAt.dateValue(), cursor.id)
    }
}

final class ChatSurpriseWatchTests: XCTestCase {
    private static let hour: Int64 = 3600
    /// Tuesday, January 12, 2027, 2 PM Mountain time.
    private let sent: Int64 = 1_799_787_600
    private let chat = FakeSurpriseChat()
    private let watch = ChatSurpriseWatch(sentenceHash: FakeSurpriseChat.sentenceHash)

    private var shownIds: [String] { watch.lines.map(\.id) }

    private func addSentence(_ id: String, at time: Int64) {
        chat.add(id, at: time, FakeSurpriseChat.sentence)
    }

    private func open(at time: Int64, isTestBuild: Bool? = true) {
        watch.start(isTestBuild: isTestBuild, now: Date(timeIntervalSince1970: Double(time)), listen: chat.listen)
        tick(time)
    }

    private func tick(_ time: Int64) {
        watch.tick(now: Date(timeIntervalSince1970: Double(time)), memberIds: ["ann", "ben", "cat"])
    }

    private func from(_ time: Int64) -> MessageRange {
        .from(MessageCursor(id: "0", createdAt: Timestamp(seconds: time, nanoseconds: 0)))
    }

    private func lineIds(_ id: String, _ count: Int) -> [String] { (0..<count).map { "\(id)/line/\($0)" } }

    func testFindsAStartFarBeforeTheLoadedMessages() {
        addSentence("start", at: sent)
        for number in 0..<300 { chat.add("m\(number)", at: sent + 60 + Int64(number) * 700) }
        open(at: sent + 71 * Self.hour)
        XCTAssertGreaterThanOrEqual(shownIds.count, 8)
        XCTAssertEqual(shownIds, lineIds("start", shownIds.count))
    }

    func testListensOnceWhenThereIsNoSentence() {
        chat.add("old", at: sent - 300 * Self.hour, FakeSurpriseChat.sentence)
        chat.add("m", at: sent - 60)
        open(at: sent)
        XCTAssertEqual(chat.ranges, [from(sent - 109 * Self.hour)])
        XCTAssertEqual(shownIds, [])
    }

    func testLooksFurtherBackForAnEarlierStart() {
        addSentence("older", at: sent - 160 * Self.hour)
        addSentence("newer", at: sent - 100 * Self.hour)
        chat.isOffline = true
        open(at: sent - 76 * Self.hour)
        XCTAssertEqual(shownIds, [])
        chat.confirm()
        // The newer one was sent while the older one ran.
        XCTAssertEqual(chat.ranges, [from(sent - 185 * Self.hour), from(sent - 269 * Self.hour)])
        XCTAssertEqual(shownIds, lineIds("older", 18))
        XCTAssertEqual(chat.listenerCount, 1)
    }

    func testGivesNothingOutWhileLookingFurtherBack() {
        addSentence("older", at: sent - 160 * Self.hour)
        addSentence("newer", at: sent - 60 * Self.hour)
        var answers: [(MessagePageSnapshot) -> Void] = []
        watch.start(isTestBuild: true, now: Date(timeIntervalSince1970: Double(sent))) { _, onChange in
            answers.append(onChange)
            return {}
        }
        tick(sent)
        func answer(_ ids: String..., isFromCache: Bool = false) {
            let messages = chat.messages.filter { ids.contains($0.id) }
            answers.last?(MessagePageSnapshot(
                messages: messages, documentCount: messages.count, oldest: nil, isFromCache: isFromCache
            ))
        }
        answer("newer")
        XCTAssertEqual(answers.count, 2)
        XCTAssertEqual(shownIds, [])
        answer("newer", isFromCache: true)
        XCTAssertEqual(shownIds, [])
        answer("older", "newer")
        XCTAssertEqual(answers.count, 3)
        XCTAssertEqual(shownIds, [])
        answer("older", "newer")
        XCTAssertEqual(answers.count, 3)
        // The older one is over, and the newer one never counted.
        XCTAssertEqual(shownIds, [])
        answer("newer")
        XCTAssertGreaterThan(shownIds.count, 0)
    }

    func testWaitsForTheServer() {
        addSentence("first", at: sent)
        addSentence("second", at: sent + Self.hour)
        chat.isOffline = true
        chat.missingIds = ["first"]
        open(at: sent + 71 * Self.hour)
        for hour in 71..<73 { tick(sent + Int64(hour) * Self.hour) }
        XCTAssertEqual(shownIds, [])
        chat.confirm()
        XCTAssertEqual(shownIds.first, "first/line/0")
    }

    func testDeletingOrEditingTheStartRemovesTheLines() {
        for change in [{ $0.isDeleted = true; $0.text = nil }, { $0.editedAt = Date() }] as [(inout Message) -> Void] {
            let chat = FakeSurpriseChat(), watch = ChatSurpriseWatch(sentenceHash: FakeSurpriseChat.sentenceHash)
            let now = Date(timeIntervalSince1970: Double(sent + 71 * Self.hour))
            chat.add("start", at: sent, FakeSurpriseChat.sentence)
            watch.start(isTestBuild: true, now: now, listen: chat.listen)
            watch.tick(now: now, memberIds: ["ann", "ben"])
            XCTAssertFalse(watch.lines.isEmpty)
            chat.change("start", change)
            XCTAssertEqual(watch.lines, [])
        }
    }

    func testTheSecondCountsOnceTheFirstIsDeleted() {
        addSentence("first", at: sent)
        addSentence("second", at: sent + Self.hour)
        open(at: sent + 71 * Self.hour)
        XCTAssertEqual(shownIds.first, "first/line/0")
        chat.change("first") { $0.isDeleted = true }
        XCTAssertEqual(shownIds.first, "second/line/0")
    }

    func testFindsAStartWhoseTextArrivesLate() {
        chat.add("start", at: sent, nil)
        open(at: sent + 71 * Self.hour)
        XCTAssertEqual(shownIds, [])
        chat.change("start") { $0.text = FakeSurpriseChat.sentence }
        XCTAssertGreaterThan(shownIds.count, 0)
    }

    func testAMessageThatIsStillBeingSentDoesNotCount() {
        open(at: sent)
        addSentence("start", at: sent)
        chat.change("start") { $0.isSending = true }
        tick(sent + 71 * Self.hour)
        XCTAssertEqual(shownIds, [])
        chat.change("start") { $0.isSending = false }
        XCTAssertGreaterThan(shownIds.count, 0)
        XCTAssertEqual(chat.ranges.count, 1)
    }

    func testLinesStayWhenTheConnectionDrops() {
        addSentence("start", at: sent)
        open(at: sent + 71 * Self.hour)
        let shown = shownIds
        chat.isOffline = true
        chat.sendAll()
        XCTAssertEqual(shownIds, shown)
        tick(sent + 73 * Self.hour)
        XCTAssertEqual(shownIds, lineIds("start", 18))
    }

    func testLinesComeWithTheClockAndGoAtTheEnd() {
        addSentence("start", at: sent)
        open(at: sent + 60)
        let start = ChatSurprise.Start(messageId: "start", sentAt: sent)
        let times = ChatSurprise.lines(for: start, memberIds: ["ann", "ben", "cat"]).map(\.time)
        for (number, time) in times.enumerated() {
            tick(time - 1)
            XCTAssertEqual(shownIds, lineIds("start", number))
            tick(time)
            XCTAssertEqual(shownIds, lineIds("start", number + 1))
        }
        tick(ChatSurprise.goneAt(start) - 1)
        XCTAssertEqual(shownIds, lineIds("start", 18))
        tick(ChatSurprise.goneAt(start))
        XCTAssertEqual(shownIds, [])
        // Opened later.
        watch.stop()
        open(at: ChatSurprise.goneAt(start) + 60)
        XCTAssertEqual(shownIds, [])
    }

    func testATickThatChangesNothingUpdatesNothing() {
        addSentence("start", at: sent)
        open(at: sent + 72 * Self.hour)
        var updates = 0
        withObservationTracking { _ = watch.lines } onChange: { updates += 1 }
        for second in 1..<250 { tick(sent + 72 * Self.hour + Int64(second)) }
        chat.add("m", at: sent + 72 * Self.hour)
        XCTAssertEqual(updates, 0)
        tick(sent + 72 * Self.hour + 300)
        XCTAssertEqual(updates, 1)
    }

    func testADeletionWhileTheThreadWasAwayRemovesTheLines() {
        addSentence("start", at: sent)
        open(at: sent + 71 * Self.hour)
        let shown = shownIds
        let reads = chat.ranges.count
        watch.stop()
        XCTAssertEqual(chat.listenerCount, 0)
        XCTAssertEqual(shownIds, shown)
        chat.change("start") { $0.isDeleted = true }
        open(at: sent + 71 * Self.hour + 5)
        XCTAssertEqual(shownIds, [])
        XCTAssertEqual(chat.ranges.count, reads + 1)
    }

    func testReadsNothingUnlessItIsATestBuild() {
        addSentence("start", at: sent)
        for isTestBuild in [nil, false] as [Bool?] {
            open(at: sent + 71 * Self.hour, isTestBuild: isTestBuild)
            XCTAssertEqual(chat.ranges, [])
            XCTAssertEqual(shownIds, [])
        }
        open(at: sent + 71 * Self.hour)
        XCTAssertFalse(chat.ranges.isEmpty)
        // Asked again while it runs.
        let reads = chat.ranges.count
        open(at: sent + 71 * Self.hour)
        XCTAssertEqual(chat.ranges.count, reads)
    }
}
