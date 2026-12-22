import Foundation

/// iOS dictation can finish transcribing after Send cleared the message box, and then writes
/// the end of the already sent text back into it. This spots that late write so the box can
/// be cleared again, without touching a new message the person starts right after sending.
///
/// Pure value type with no clock of its own (callers pass `now`), so it can be unit tested.
struct DictationEcho: Equatable {
    /// How long after a send (or the last late write) dictation may still write back.
    static let window: TimeInterval = 3

    private var sentWords: [String] = []
    private var wasDictating = false
    private var deadline: Date?
    private var lastDraft = ""

    /// Call when a message is sent and the box is cleared.
    /// - Parameter wasDictating: Dictation was known to be running at that moment.
    mutating func messageSent(_ text: String, wasDictating: Bool, now: Date) {
        sentWords = Self.words(in: text)
        self.wasDictating = wasDictating
        deadline = now.addingTimeInterval(Self.window)
        lastDraft = ""
    }

    /// Call when the draft is about to be set on purpose (a failed send puts the text back).
    mutating func reset() {
        self = DictationEcho()
    }

    /// Call for every draft change. True when `draft` is dictation writing sent text back,
    /// and the box should be cleared.
    mutating func shouldClear(draft: String, now: Date) -> Bool {
        guard let deadline else { return false }
        guard now <= deadline else {
            reset()
            return false
        }
        let previous = lastDraft
        lastDraft = draft
        guard isEcho(draft, previous: previous) else { return false }
        // Dictation may revise the same text more than once.
        self.deadline = now.addingTimeInterval(Self.window)
        lastDraft = ""
        return true
    }

    private func isEcho(_ draft: String, previous: String) -> Bool {
        let draftWords = Self.words(in: draft)
        guard !draftWords.isEmpty else { return false }

        // Typing adds a character at a time; swipe typing and suggestions add one word.
        // Only dictation (or a paste) adds several words in one change.
        let inserted = String(draft.dropFirst(draft.commonPrefix(with: previous).count))
        let insertedWords = Self.words(in: inserted).count
        guard insertedWords >= 2 || (wasDictating && inserted.count > 1) else { return false }

        // Compare with the end of the sent text, in order. Not an exact match, because the
        // final transcription may revise a word ("five" becomes "5").
        let tail = Array(sentWords.suffix(draftWords.count + 2))
        let matches = Self.commonSubsequenceLength(draftWords, tail)
        return Double(matches) >= Double(draftWords.count) * 0.6
    }

    /// Lowercased words without punctuation. Also splits languages written without spaces.
    static func words(in text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, _ in
            if let word { result.append(word.lowercased()) }
        }
        return result
    }

    private static func commonSubsequenceLength(_ a: [String], _ b: [String]) -> Int {
        var row = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var diagonal = 0
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = x == y ? diagonal + 1 : max(above, row[j])
                diagonal = above
            }
        }
        return row[b.count]
    }
}
