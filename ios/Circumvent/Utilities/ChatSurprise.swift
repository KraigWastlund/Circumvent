import Foundation

/// A family prank, and temporary. When someone sends one exact sentence in a chat, that chat shows
/// made-up chat events for three days ("Someone was removed from the conversation."), then says it
/// was a joke. A day later they are gone. The lines are only drawn on the screen: nothing is
/// written, nobody is removed, and nothing is sent.
///
/// The sentence isn't written here because it contains a family's name and this repo is public.
/// Only its hash is.
///
/// This is temporary and stays on its own branch: do not merge it into main. Builds made from this
/// branch may only go to testers. Take it out before any public release in the App Store or on
/// Google Play. It runs only in TestFlight and debug builds.
///
/// Every phone works out the same lines from the message's ID and time, so Android has the same
/// rules (ChatSurprise.kt). Change both or neither.
///
/// Pure functions, no views, no clock of their own, so they can be unit tested. Times are whole
/// seconds since 1970.
enum ChatSurprise {
    /// A message that started it.
    struct Start: Equatable {
        var messageId: String
        var sentAt: Int64
    }

    struct Line: Identifiable, Equatable {
        let id: String
        let time: Int64
        fileprivate let number: Int
        /// The members it can name: A, B and C.
        fileprivate let people: [String]

        var date: Date { Date(timeIntervalSince1970: TimeInterval(time)) }

        /// - Parameter names: uid -> name, without the people whose name isn't known.
        func text(names: [String: String]) -> String {
            let shown = people.map { uid in
                names[uid].flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? "Someone"
            }
            return ChatSurprise.text(number, a: shown[0], b: shown[1], c: shown[2])
        }
    }

    static let sentenceHash: UInt64 = 0x12c5_0c4f_b296_60bd

    private static let minute: Int64 = 60
    private static let hour: Int64 = 60 * minute
    private static let day: Int64 = 24 * hour
    private static let gap = 10 * minute
    private static let firstWait = 30 * minute
    private static let revealWait = 5 * minute
    private static let linesPerDay = [3, 5, 8]

    /// Longer than it can last from the message until the lines are gone: 72 hours, up to 12 more
    /// until 8 AM, 5 minutes and 24 hours.
    static let longest = 109 * hour

    private static func text(_ number: Int, a: String, b: String, c: String) -> String {
        switch number {
        case 0: return "\(a) was removed from the conversation."
        case 1: return "\(a) was added to the conversation."
        case 2: return "Text Message • RCS"
        case 3: return "\(b) named the conversation \"New Group (2)\"."
        case 4: return "\(c) was removed from the conversation."
        case 5: return "\(c) added \(c) to the conversation."
        case 6: return "Not Encrypted"
        case 7: return "Sort Of Encrypted"
        case 8: return "\(b) was added to the conversation. \(b) is now here twice."
        case 9: return "Text Message • Fax"
        case 10: return "\(a) tried to leave the conversation. The conversation said no."
        case 11: return "The conversation named \(c) \"New Group (3)\"."
        case 12: return "Encryption has left the conversation."
        case 13: return "Someone was added. Nobody knows who."
        case 14: return "\(a) named the conversation \"\(a) named the conversation\"."
        case 15: return "The conversation was removed from the conversation."
        case 16: return "Everyone was removed from the conversation."
        default: return "Just kidding! Nobody was removed. This is Yak Yak, not the old group text."
        }
    }

    // MARK: The sentence

    /// Capitals, extra spaces and line breaks don't matter. A fixed list of characters, because
    /// Swift and Kotlin don't agree on every capital and space.
    static func matches(_ text: String, sentenceHash: UInt64 = sentenceHash) -> Bool {
        var plain = String.UnicodeScalarView()
        var needsSpace = false
        for scalar in text.unicodeScalars {
            switch scalar {
            case " ", "\t", "\n", "\r", "\u{A0}":
                needsSpace = !plain.isEmpty
            default:
                if needsSpace { plain.append(" ") }
                needsSpace = false
                plain.append(("A"..."Z").contains(scalar) ? Unicode.Scalar(scalar.value + 32)! : scalar)
            }
        }
        return StickyNote.stableHash(String(plain)) == sentenceHash
    }

    /// Whether the message can start it. One that was edited can't, whatever it says now.
    static func isSentence(_ message: Message, sentenceHash: UInt64 = sentenceHash) -> Bool {
        guard message.type == .text, message.gif == nil, message.poll == nil, message.game == nil,
              !message.isSending, !message.isDeleted, message.editedAt == nil,
              let text = message.text else { return false }
        return matches(text, sentenceHash: sentenceHash)
    }

    /// The messages that start it: the first with the sentence, then the first one sent after the
    /// lines of that one are gone, and so on.
    /// - Parameter messages: Oldest first.
    static func starts(in messages: [Message], sentenceHash: UInt64 = sentenceHash) -> [Start] {
        var starts: [Start] = []
        for message in messages where isSentence(message, sentenceHash: sentenceHash) {
            let sentAt = seconds(message.createdAt)
            if let last = starts.last, sentAt < goneAt(last) { continue }
            starts.append(Start(messageId: message.id, sentAt: sentAt))
        }
        return starts
    }

    static func seconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down))
    }

    // MARK: The lines

    /// Every line of one start, in order. None when fewer than two people are left in the chat.
    static func lines(for start: Start, memberIds: [String]) -> [Line] {
        guard memberIds.count > 1 else { return [] }
        // By hash, so someone who joins or leaves changes as few names as possible.
        let sorted = memberIds
            .map { (hash: StickyNote.stableHash("\(start.messageId)/person/\($0)"), uid: $0) }
            .sorted { ($0.hash, $0.uid) < ($1.hash, $1.uid) }
            .map(\.uid)
        let people = [sorted[0], sorted[1], sorted.count > 2 ? sorted[2] : sorted[0]]
        let ending = ending(start)
        let times = linesPerDay.indices.flatMap { times(onDay: $0, of: start) } + [ending, ending + revealWait]
        return times.enumerated().map { number, time in
            Line(id: "\(start.messageId)/line/\(number)", time: time, number: number, people: people)
        }
    }

    /// The lines on screen at `now`: those whose time has come, until all of them are gone.
    static func shownLines(starts: [Start], memberIds: [String], now: Int64) -> [Line] {
        guard let start = starts.last(where: { $0.sentAt <= now }), now < goneAt(start) else { return [] }
        return lines(for: start, memberIds: memberIds).filter { $0.time <= now }
    }

    static func goneAt(_ start: Start) -> Int64 {
        ending(start) + revealWait + day
    }

    /// 72 hours after the message, or the next 8 AM if that is at night.
    private static func ending(_ start: Start) -> Int64 {
        let end = start.sentAt + Int64(linesPerDay.count) * day
        return wakingHours(from: end, to: end + day)[0].lowerBound
    }

    /// Random times at least `gap` apart: that much is set aside for each line first, and the
    /// lines are spread over the rest.
    private static func times(onDay index: Int, of start: Start) -> [Int64] {
        let count = Int64(linesPerDay[index])
        let dayStart = start.sentAt + Int64(index) * day
        let hours = wakingHours(from: index == 0 ? dayStart + firstWait : dayStart, to: dayStart + day - gap)
        let free = hours.reduce(0) { $0 + $1.upperBound - $1.lowerBound } - (count - 1) * gap
        return (0..<count)
            .map { StickyNote.stableHash("\(start.messageId)/\(index + 1)/\($0)") % UInt64(free) }
            .sorted()
            .enumerated()
            .compactMap { position, offset in
                var left = Int64(offset) + Int64(position) * gap
                for range in hours {
                    let length = range.upperBound - range.lowerBound
                    if left < length { return range.lowerBound + left }
                    left -= length
                }
                return nil
            }
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }()

    /// The parts between 8 AM and 9 PM Mountain time.
    private static func wakingHours(from start: Int64, to end: Int64) -> [Range<Int64>] {
        var hours: [Range<Int64>] = []
        var date = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(start)))
        while true {
            let morning = seconds(date, hour: 8)
            guard morning < end else { return hours }
            let from = max(start, morning), to = min(end, seconds(date, hour: 21))
            if from < to { hours.append(from..<to) }
            // Past the end of a month is the next month.
            date.day! += 1
        }
    }

    private static func seconds(_ date: DateComponents, hour: Int) -> Int64 {
        var date = date
        date.hour = hour
        return seconds(calendar.date(from: date)!)
    }

    // MARK: Their place

    /// The lines to draw under each message, by message ID: under the last loaded one that isn't
    /// newer. A line older than every loaded message has no place yet.
    /// - Parameter messages: The loaded part of the chat, oldest first.
    static func places(of lines: [Line], in messages: [Message]) -> [String: [Line]] {
        guard !lines.isEmpty else { return [:] }
        var places: [String: [Line]] = [:]
        for line in lines {
            guard let message = messages.last(where: { seconds($0.createdAt) <= line.time }) else { continue }
            places[message.id, default: []].append(line)
        }
        return places
    }

    /// The messages and the lines under them as rows for `ThreadDays`.
    static func dayRows(_ messages: [Message], places: [String: [Line]]) -> [(id: String, date: Date)] {
        guard !places.isEmpty else { return messages.map { ($0.id, $0.createdAt) } }
        return messages.flatMap { message in
            [(message.id, message.createdAt)] + (places[message.id] ?? []).map { ($0.id, $0.date) }
        }
    }
}
