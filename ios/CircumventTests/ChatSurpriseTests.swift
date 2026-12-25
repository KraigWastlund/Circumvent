import XCTest
@testable import Circumvent

/// Checks the rules against the examples Android's tests read too (ChatSurpriseTest.kt).
final class ChatSurpriseTests: XCTestCase {
    private struct Examples: Decodable {
        struct Schedule: Decodable {
            struct Line: Decodable, Equatable {
                let at: Int64
                let text: String
            }

            let about: String
            let id: String
            let sentAtMs: Int64
            let memberIds: [String]
            let names: [String: String]
            let lines: [Line]
            let goneAt: Int64
        }

        struct History: Decodable {
            struct Entry: Decodable {
                let id: String
                let sentAtMs: Int64
                let text: String?
                var gif, poll, event, sending, edited, deleted: Bool?
            }

            let about: String
            let messages: [Entry]
            let starts: [String]
        }

        let sentence: String
        let sentenceHash: String
        let matching: [String]
        let notMatching: [String]
        let schedules: [Schedule]
        let histories: [History]
    }

    private static let examples: Examples = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/chatSurprise.json")
        return try! JSONDecoder().decode(Examples.self, from: Data(contentsOf: url))
    }()

    private var examples: Examples { Self.examples }
    private var sentenceHash: UInt64 { UInt64(examples.sentenceHash)! }
    private let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat", "dan": "Dan"]

    private let mountain: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }()

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Int64 {
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return ChatSurprise.seconds(mountain.date(from: parts)!)
    }

    private func start(_ sentAt: Int64, id: String = "m") -> ChatSurprise.Start {
        ChatSurprise.Start(messageId: id, sentAt: sentAt)
    }

    private func message(_ id: String, _ sentAt: Int64) -> Message {
        Message(id: id, chatId: "c", senderId: "ann", type: .text, text: examples.sentence,
                createdAt: Date(timeIntervalSince1970: Double(sentAt)))
    }

    // MARK: Examples

    func testSentence() {
        for text in examples.matching {
            XCTAssertTrue(ChatSurprise.matches(text, sentenceHash: sentenceHash), text.debugDescription)
        }
        for text in examples.notMatching {
            XCTAssertFalse(ChatSurprise.matches(text, sentenceHash: sentenceHash), text.debugDescription)
        }
        XCTAssertFalse(ChatSurprise.matches(examples.sentence), "The app looks for another sentence")
    }

    func testLinesNamesAndTimes() {
        for example in examples.schedules {
            let message = Message(
                id: example.id, chatId: "c", senderId: "ann", type: .text, text: examples.sentence,
                createdAt: Date(timeIntervalSince1970: Double(example.sentAtMs) / 1000)
            )
            let starts = ChatSurprise.starts(in: [message], sentenceHash: sentenceHash)
            XCTAssertEqual(starts, [start(example.sentAtMs / 1000, id: example.id)], example.about)
            for memberIds in [example.memberIds, example.memberIds.reversed()] {
                let lines = ChatSurprise.lines(for: starts[0], memberIds: memberIds)
                XCTAssertEqual(
                    lines.map { Examples.Schedule.Line(at: $0.time, text: $0.text(names: example.names)) },
                    example.lines, example.about
                )
            }
            XCTAssertEqual(ChatSurprise.goneAt(starts[0]), example.goneAt, example.about)
        }
    }

    func testMessagesThatStartIt() {
        for example in examples.histories {
            let messages = example.messages.map { entry in
                Message(
                    id: entry.id, chatId: "c", senderId: "ann", type: entry.event == true ? .memberAdded : .text,
                    text: entry.text,
                    gif: entry.gif == true ? GifAttachment(url: "https://example.com/a.gif", width: 1, height: 1) : nil,
                    poll: entry.poll == true ? Poll(question: "?", options: ["A", "B"]) : nil,
                    createdAt: Date(timeIntervalSince1970: Double(entry.sentAtMs) / 1000),
                    editedAt: entry.edited == true ? Date() : nil,
                    isDeleted: entry.deleted == true,
                    isSending: entry.sending == true
                )
            }
            XCTAssertEqual(
                ChatSurprise.starts(in: messages, sentenceHash: sentenceHash).map(\.messageId), example.starts, example.about
            )
        }
    }

    func testAGameCardDoesNotStartIt() {
        var card = message("m", 0)
        card.game = .trivia(gameId: "m", level: .easy)
        XCTAssertEqual(ChatSurprise.starts(in: [card], sentenceHash: sentenceHash), [])
    }

    // MARK: Times

    /// Also a week around every change of the clocks in 2026 and 2027.
    func testTimesKeepTheRules() {
        var longest: Int64 = 0
        for (year, month, day) in [(2026, 3, 3), (2026, 10, 27), (2027, 3, 9), (2027, 11, 2), (2026, 12, 28)] {
            let first = at(year, month, day, 0)
            for minute in stride(from: Int64(0), to: 8 * 24 * 60, by: 7) {
                let sentAt = first + minute * 60 + minute % 60
                let start = self.start(sentAt, id: "m\(minute)")
                let times = ChatSurprise.lines(for: start, memberIds: ["ann", "ben"]).map(\.time)
                XCTAssertEqual(times.count, 18)
                let days = times.prefix(16).map { ($0 - sentAt) / 86_400 }
                XCTAssertEqual(days, [0, 0, 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2])
                XCTAssertGreaterThanOrEqual(times[0], sentAt + 30 * 60)
                for time in times.prefix(17) {
                    let hour = mountain.component(.hour, from: Date(timeIntervalSince1970: Double(time)))
                    XCTAssertTrue((8..<21).contains(hour), "\(start) at \(hour)")
                }
                XCTAssertTrue(zip(times, times.dropFirst()).prefix(16).allSatisfy { $1 - $0 >= 600 }, "\(start)")
                XCTAssertGreaterThanOrEqual(times[16], sentAt + 72 * 3600)
                XCTAssertEqual(times[17], times[16] + 300)
                XCTAssertEqual(ChatSurprise.goneAt(start), times[17] + 24 * 3600)
                longest = max(longest, ChatSurprise.goneAt(start) - sentAt)
            }
        }
        XCTAssertLessThan(longest, ChatSurprise.longest)
        XCTAssertGreaterThan(longest, 107 * 3600)
    }

    func testEndingWaitsForTheMorning() {
        func endings(_ sentAt: Int64) -> [Int64] {
            ChatSurprise.lines(for: start(sentAt), memberIds: ["ann", "ben"]).suffix(2).map(\.time)
        }
        XCTAssertEqual(endings(at(2027, 1, 12, 21)), [at(2027, 1, 16, 8), at(2027, 1, 16, 8, 5)])
        XCTAssertEqual(endings(at(2027, 1, 12, 7, 59)), [at(2027, 1, 15, 8), at(2027, 1, 15, 8, 5)])
        XCTAssertEqual(endings(at(2027, 1, 12, 8)), [at(2027, 1, 15, 8), at(2027, 1, 15, 8, 5)])
        XCTAssertEqual(endings(at(2027, 1, 12, 20, 58)), [at(2027, 1, 15, 20, 58), at(2027, 1, 15, 21, 3)])
    }

    // MARK: People

    func testSomeoneWhoJoinsChangesNoNameUnlessTheySortFirst() {
        let start = self.start(at(2027, 1, 12, 14))
        let everyone = ["ann", "ben", "cat", "dan"]
        let before = ChatSurprise.lines(for: start, memberIds: everyone).map { $0.text(names: names) }
        // Whoever isn't named sorts after the three who are.
        let unnamed = everyone.filter { uid in !before.contains { $0.contains(names[uid]!) } }
        XCTAssertEqual(unnamed.count, 1)
        let without = everyone.filter { $0 != unnamed[0] }
        XCTAssertEqual(ChatSurprise.lines(for: start, memberIds: without).map { $0.text(names: names) }, before)
    }

    // MARK: What shows when

    func testLinesShowWhenTheirTimeComesUntilAllAreGone() {
        let first = start(at(2027, 1, 12, 14), id: "a")
        let second = start(ChatSurprise.goneAt(first), id: "b")
        func shown(_ now: Int64) -> [String] {
            ChatSurprise.shownLines(starts: [first, second], memberIds: ["ann", "ben"], now: now).map(\.id)
        }
        let times = ChatSurprise.lines(for: first, memberIds: ["ann", "ben"]).map(\.time)
        XCTAssertEqual(shown(first.sentAt - 1), [])
        XCTAssertEqual(shown(times[0] - 1), [])
        XCTAssertEqual(shown(times[0]), ["a/line/0"])
        XCTAssertEqual(shown(times[17]).count, 18)
        XCTAssertEqual(shown(second.sentAt - 1).count, 18)
        XCTAssertEqual(shown(second.sentAt), [])
        XCTAssertEqual(shown(second.sentAt + 2 * 86_400).first, "b/line/0")
    }

    // MARK: Places

    func testLinesGoUnderTheLastMessageThatIsNotNewer() {
        let lines = Array(ChatSurprise.lines(for: start(at(2027, 1, 12, 9)), memberIds: ["ann", "ben"]).prefix(4))
        func places(_ messages: [Message]) -> [String: [Int64]] {
            ChatSurprise.places(of: lines, in: messages).mapValues { $0.map(\.time) }
        }
        let times = lines.map(\.time)
        XCTAssertEqual(places([]), [:])
        XCTAssertEqual(places([message("late", times[3] + 1)]), [:])
        // The first is older than every loaded message.
        XCTAssertEqual(
            places([message("a", times[0] + 1), message("b", times[2] - 1), message("c", times[3])]),
            ["a": [times[1]], "b": [times[2]], "c": [times[3]]]
        )
        // In the same second, also when the message came later in it.
        var sameSecond = message("same", times[1])
        sameSecond.createdAt.addTimeInterval(0.9)
        XCTAssertEqual(places([message("a", times[0] - 5), sameSecond]), ["a": [times[0]], "same": Array(times[1...])])
    }

    func testTheFirstThingOfADayGetsTheDateLine() {
        let lines = Array(ChatSurprise.lines(for: start(at(2027, 1, 12, 9)), memberIds: ["ann", "ben"]).prefix(4))
        // The fourth comes a day after the message.
        let line = lines.last!
        let morning = ChatSurprise.seconds(mountain.startOfDay(for: line.date))
        let messages = [message("before", morning - 60), message("after", line.time + 60)]
        let places = ChatSurprise.places(of: [line], in: messages)
        XCTAssertEqual(
            ThreadDays.startIds(ChatSurprise.dayRows(messages, places: places), calendar: mountain), ["before", line.id]
        )
        XCTAssertEqual(
            ThreadDays.startIds(ChatSurprise.dayRows(messages, places: [:]), calendar: mountain), ["before", "after"]
        )
    }
}
