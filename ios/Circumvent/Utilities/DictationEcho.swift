import Foundation

/// iOS dictation can finish transcribing after Send cleared the message box, and then writes
/// the already sent text (or the end of it) back, all at once or word by word. This spots those
/// late writes so the box can be cleared again, without touching a new message the person
/// starts right after sending.
///
/// Pure value type with no clock of its own (callers pass `now`), so it can be unit tested.
struct DictationEcho: Equatable {
    /// How long after a send (or the last late write) several sent words at once are an echo.
    static let window: TimeInterval = 10
    /// The same for single words and looser matches. Shorter than it takes to start and
    /// speak a new dictation.
    static let strictWindow: TimeInterval = 4

    private var sentWords: [String] = []
    private var mayBeDictated = false
    private var wasDictating = false
    private var lastActivity: Date?
    private var lastDraft = ""
    private var typedLetters = 0

    /// Call when a message is sent and the box is cleared.
    /// - Parameters:
    ///   - mayBeDictated: Whole words were added at once while writing it.
    ///   - wasDictating: The keyboard reported dictation while writing it.
    mutating func messageSent(_ text: String, mayBeDictated: Bool, wasDictating: Bool, now: Date) {
        self = DictationEcho()
        sentWords = Self.words(in: text)
        self.mayBeDictated = mayBeDictated || wasDictating
        self.wasDictating = wasDictating
        lastActivity = now
    }

    /// Call when the draft is set on purpose (a failed send puts the text back, or a paste).
    mutating func reset() {
        self = DictationEcho()
    }

    /// Call for every draft change. True when `draft` is dictation writing sent text back,
    /// and the box should be cleared.
    mutating func shouldClear(draft: String, now: Date) -> Bool {
        guard let lastActivity else { return false }
        let elapsed = now.timeIntervalSince(lastActivity)
        guard elapsed <= Self.window else {
            reset()
            return false
        }

        let inserted = Self.insertedText(from: lastDraft, to: draft)
        lastDraft = draft
        if inserted.count == 1, inserted.first?.isLetter == true {
            typedLetters += 1
            // One letter can be a dictated "I"; two in a row is someone typing.
            if typedLetters >= 2 {
                reset()
                return false
            }
        }

        let draftWords = Self.words(in: draft)
        guard !draftWords.isEmpty, !inserted.isEmpty else { return false }
        let isRecent = elapsed <= Self.strictWindow
        guard matchesSentText(draftWords, minimumShare: isRecent ? 0.6 : 0.8) else { return false }

        // Typing adds a character at a time; swipe typing and suggestions add one word.
        // Only dictation (or a paste, which callers reset for) adds several words at once.
        let severalAtOnce = Self.words(in: inserted).count >= 2
        let wordByWord = mayBeDictated && isRecent && typedLetters == 0
            && (wasDictating || draftWords.count >= 2 || draftWords == sentWords)
        if severalAtOnce || wordByWord {
            self.lastActivity = now
            lastDraft = ""
            typedLetters = 0
            return true
        }
        // Maybe the first word of an echo: allow time for the next one.
        if mayBeDictated, isRecent { self.lastActivity = now }
        return false
    }

    /// Not an exact match with the start or end of the sent text, because the final
    /// transcription may revise a word ("five" becomes "5"). Anywhere else it must be exact.
    private func matchesSentText(_ words: [String], minimumShare: Double) -> Bool {
        let needed = Double(words.count) * minimumShare
        for part in [sentWords.suffix(words.count + 2), sentWords.prefix(words.count + 2)]
        where Double(Self.commonSubsequenceLength(words, Array(part))) >= needed {
            return true
        }
        guard words.count <= sentWords.count else { return false }
        return (0...(sentWords.count - words.count)).contains { start in
            sentWords[start..<(start + words.count)].elementsEqual(words)
        }
    }

    /// The part of `new` that isn't at the start of `old`.
    static func insertedText(from old: String, to new: String) -> String {
        String(new.dropFirst(new.commonPrefix(with: old).count))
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
