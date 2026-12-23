import Foundation

/// A message as search keeps it: only what's needed to find it and show a result.
struct SearchableMessage: Codable, Equatable, Sendable {
    let id: String
    let senderId: String
    let text: String
    let createdAt: Date
    /// The text's words, each with a space in front, so " pass" finds words that start with "pass".
    let words: String

    /// nil for anything without words to find: deleted messages, photos, videos, voice
    /// messages, GIFs, and lines like "Kraig added Logan".
    init?(_ message: Message) {
        guard let text = MessageHelpers.copyableText(for: message) else { return nil }
        id = message.id
        senderId = message.senderId
        self.text = text
        createdAt = message.createdAt
        words = MessageSearchLogic.words(in: text).map { " " + $0.word }.joined()
    }
}

struct MessageSearchResult: Identifiable, Equatable, Sendable {
    var chatId: String
    var message: SearchableMessage

    var id: String { "\(chatId)/\(message.id)" }
}

/// A chat's searchable messages, and up to when they are complete.
struct ChatSearchIndex: Codable, Equatable, Sendable {
    /// Server times of the latest new, edited and deleted message seen. Later ones are still to be fetched.
    struct Progress: Codable, Equatable, Sendable {
        var created: Date
        var edited: Date
        var deleted: Date

        init(allBefore date: Date) {
            created = date
            edited = date
            deleted = date
        }

        subscript(change: MessageChange) -> Date {
            get {
                switch change {
                case .created: return created
                case .edited: return edited
                case .deleted: return deleted
                }
            }
            set {
                switch change {
                case .created: created = newValue
                case .edited: edited = newValue
                case .deleted: deleted = newValue
                }
            }
        }
    }

    private(set) var messages: [String: SearchableMessage] = [:]
    /// nil until the whole chat was read once.
    var progress: Progress?

    /// Adds and replaces messages, and drops deleted ones. Returns whether anything changed.
    @discardableResult
    mutating func apply(_ changed: [Message]) -> Bool {
        var didChange = false
        for message in changed {
            let entry = SearchableMessage(message)
            guard messages[message.id] != entry else { continue }
            messages[message.id] = entry
            didChange = true
        }
        return didChange
    }
}

/// The ways a message can change what search finds.
enum MessageChange: String, CaseIterable, Sendable {
    case created, edited, deleted

    /// Server timestamp on the message document.
    var field: String {
        switch self {
        case .created: return "createdAt"
        case .edited: return "editedAt"
        case .deleted: return "deletedAt"
        }
    }

    func date(of message: Message) -> Date? {
        switch self {
        case .created: return message.createdAt
        case .edited: return message.editedAt
        case .deleted: return message.deletedAt
        }
    }
}

/// What to look for. A message matches when it has every term.
struct MessageSearchQuery: Equatable, Sendable {
    /// Beginnings of words, folded like `SearchableMessage.words`.
    private(set) var terms: [String] = []
    /// For emoji, and for languages that don't put spaces between words: found anywhere in the text.
    private(set) var fragments: [String] = []

    /// nil when there is too little to search for.
    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let words = MessageSearchLogic.words(in: trimmed, splittingHyphens: false).map(\.word)
            .filter { seen.insert($0).inserted }
        fragments = words.filter(MessageSearchLogic.isWrittenWithoutSpaces)
        let spaced = words.filter { !MessageSearchLogic.isWrittenWithoutSpaces($0) }
        // "what was the wifi password?" should find "The wifi password is …".
        let meaningful = spaced.filter { !MessageSearchLogic.commonWords.contains($0) }
        terms = meaningful.isEmpty && fragments.isEmpty ? spaced : meaningful
        if words.isEmpty {
            guard !trimmed.isEmpty else { return nil }
            fragments = [MessageSearchLogic.fold(trimmed)]
        } else if fragments.isEmpty, terms.allSatisfy({ $0.count < 2 }) {
            return nil
        }
    }

    func matches(_ message: SearchableMessage) -> Bool {
        guard terms.allSatisfy({ message.words.range(of: " " + $0, options: .literal) != nil }) else { return false }
        guard !fragments.isEmpty else { return true }
        let text = MessageSearchLogic.fold(message.text)
        return fragments.allSatisfy { text.range(of: $0, options: .literal) != nil }
    }
}

/// Search rules. Pure logic so it can be unit tested.
enum MessageSearchLogic {
    static let maxResults = 200

    /// Left out of a search that also has other words.
    static let commonWords: Set<String> = [
        "a", "an", "and", "are", "at", "be", "can", "did", "do", "does", "for", "had", "has", "have",
        "how", "i", "in", "is", "it", "me", "my", "of", "on", "or", "our", "that", "the", "their",
        "this", "to", "was", "we", "were", "what", "whats", "when", "where", "wheres", "which", "who",
        "whos", "why", "with", "you", "your"
    ]

    /// Ignores case, accents, and full-width forms.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The words of `text`, folded, with where they are. Apostrophes are dropped ("dont" finds
    /// "don't"). "Wi-Fi" gives "wi", "fi" and "wifi", or only "wifi" without `splittingHyphens`.
    static func words(
        in text: String,
        splittingHyphens: Bool = true
    ) -> [(word: String, range: Range<String.Index>)] {
        var result: [(word: String, range: Range<String.Index>)] = []
        func isWordCharacter(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        func isApostrophe(_ character: Character) -> Bool { character == "'" || character == "’" }
        func isHyphen(_ character: Character) -> Bool { character == "-" || character == "‑" }

        var parts: [(word: String, range: Range<String.Index>)] = []
        func endWord() {
            if splittingHyphens || parts.count == 1 { result += parts }
            if parts.count > 1, let first = parts.first, let last = parts.last {
                result.append((parts.map(\.word).joined(), first.range.lowerBound..<last.range.upperBound))
            }
            parts = []
        }

        var index = text.startIndex
        while index < text.endIndex {
            guard isWordCharacter(text[index]) else {
                index = text.index(after: index)
                continue
            }
            let start = index
            var end = index
            var letters = ""
            while index < text.endIndex {
                let character = text[index]
                let next = text.index(after: index)
                if isWordCharacter(character) {
                    letters.append(character)
                    end = next
                } else if !isApostrophe(character) {
                    break
                }
                index = next
            }
            parts.append((fold(letters), start..<end))
            // A single hyphen right between two words connects them.
            if index == end, index < text.endIndex, isHyphen(text[index]) {
                let next = text.index(after: index)
                if next < text.endIndex, isWordCharacter(text[next]) {
                    index = next
                    continue
                }
            }
            endWord()
        }
        return result
    }

    /// Chinese, Japanese, Thai, Lao, Khmer and Burmese.
    static func isWrittenWithoutSpaces(_ word: String) -> Bool {
        word.unicodeScalars.contains { scalar in
            if scalar.properties.isIdeographic { return true }
            switch scalar.value {
            case 0x3040...0x30FF, 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF: return true
            default: return false
            }
        }
    }

    /// Newest first, at most `limit`.
    static func results(
        for query: MessageSearchQuery,
        in chats: [String: [String: SearchableMessage]],
        limit: Int = maxResults
    ) -> (results: [MessageSearchResult], hasMore: Bool) {
        var found: [MessageSearchResult] = []
        for (chatId, messages) in chats {
            if Task.isCancelled { return ([], false) }
            for message in messages.values where query.matches(message) {
                found.append(MessageSearchResult(chatId: chatId, message: message))
            }
        }
        found.sort {
            $0.message.createdAt == $1.message.createdAt
                ? $0.id < $1.id
                : $0.message.createdAt > $1.message.createdAt
        }
        return (Array(found.prefix(limit)), found.count > limit)
    }

    /// Where `query` is found in `text`, in order and without overlaps.
    static func matchRanges(of query: MessageSearchQuery, in text: String) -> [Range<String.Index>] {
        var ranges = words(in: text)
            .filter { found in query.terms.contains { found.word.hasPrefix($0) } }
            .map(\.range)
        for fragment in query.fragments {
            var start = text.startIndex
            while let range = text.range(
                of: fragment,
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                range: start..<text.endIndex
            ), !range.isEmpty {
                ranges.append(range)
                start = range.upperBound
            }
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        return ranges.reduce(into: []) { merged, range in
            if let last = merged.last, range.lowerBound < last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
    }

    /// The part of `text` a result shows, on one line, in pieces: matches and what's between
    /// them. Starts a little before the first match, so it's visible in a long message.
    static func snippet(
        of text: String,
        query: MessageSearchQuery,
        leading: Int = 30,
        maxLength: Int = 200
    ) -> [(text: String, isMatch: Bool)] {
        let matches = matchRanges(of: query, in: text)
        var start = text.startIndex
        if let first = matches.first,
           let limit = text.index(first.lowerBound, offsetBy: -leading, limitedBy: text.startIndex),
           limit > text.startIndex {
            // From the next whole word on.
            start = text[limit..<first.lowerBound].firstIndex(where: \.isWhitespace)
                .map { text.index(after: $0) } ?? limit
        }
        let end = text.index(start, offsetBy: maxLength, limitedBy: text.endIndex) ?? text.endIndex

        var pieces: [(text: String, isMatch: Bool)] = []
        func add(_ range: Range<String.Index>, isMatch: Bool) {
            guard !range.isEmpty else { return }
            let line = String(text[range].map { $0.isNewline ? " " : $0 })
            pieces.append((line, isMatch))
        }
        if start > text.startIndex { pieces.append(("…", false)) }
        var position = start
        for match in matches where match.lowerBound < end {
            add(position..<match.lowerBound, isMatch: false)
            add(match.lowerBound..<min(match.upperBound, end), isMatch: true)
            position = min(match.upperBound, end)
        }
        add(position..<end, isMatch: false)
        if end < text.endIndex { pieces.append(("…", false)) }
        return pieces
    }
}
