import Foundation

/// A reaction: any single emoji. `rawValue` is what is stored in Firestore. The first three
/// reactions are stored by name, which builds before the other emoji know; the rest are stored
/// as the emoji itself, which those builds skip.
struct Tapback: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String

    static let thumbsUp = Tapback(stored: "thumbsUp")
    static let heart = Tapback(stored: "heart")
    static let laugh = Tapback(stored: "laugh")
    static let thumbsDown = Tapback(stored: "👎")
    static let surprised = Tapback(stored: "😮")
    static let sad = Tapback(stored: "😢")
    static let thanks = Tapback(stored: "🙏")
    static let party = Tapback(stored: "🎉")
    static let clap = Tapback(stored: "👏")

    /// Offered in the long-press menu until the person's most used ones replace them.
    static let quickPicks: [Tapback] = [
        .thumbsUp, .heart, .laugh, .thumbsDown, .surprised, .sad, .thanks, .party, .clap
    ]

    private init(stored: String) {
        rawValue = stored
    }

    /// Nil unless `rawValue` is a stored name or exactly one emoji.
    init?(rawValue: String) {
        switch rawValue {
        case "thumbsUp", "👍": self = .thumbsUp
        case "heart", "❤️", "❤": self = .heart
        case "laugh", "😂": self = .laugh
        default:
            guard Self.isSingleEmoji(rawValue) else { return nil }
            self.init(stored: rawValue)
        }
    }

    var emoji: String {
        switch self {
        case .thumbsUp: return "👍"
        case .heart: return "❤️"
        case .laugh: return "😂"
        default: return rawValue
        }
    }

    static func fromWire(_ value: String) -> Tapback? {
        Tapback(rawValue: value)
    }

    /// Keep the same as `isValidTapbackValue` in firestore.rules, or the server refuses it.
    /// `NSRegularExpression` because `String.range(of:options:)` crashes on this pattern.
    private static let singleEmoji = try? NSRegularExpression(
        pattern: #"^(?:[0-9#*]\x{FE0F}?\x{20E3}|[\x{1F1E6}-\x{1F1FF}]{2}|[\x{A9}\x{AE}\x{203C}-\x{2BFF}\x{3030}\x{303D}\x{3297}\x{3299}\x{1F000}-\x{1F1E5}\x{1F200}-\x{1FAFF}][\x{FE0F}\x{1F3FB}-\x{1F3FF}]{0,2}[\x{E0020}-\x{E007F}]*(\x{200D}[\x{A9}\x{AE}\x{203C}-\x{2BFF}\x{3030}\x{303D}\x{3297}\x{3299}\x{1F000}-\x{1F1E5}\x{1F200}-\x{1FAFF}][\x{FE0F}\x{1F3FB}-\x{1F3FF}]{0,2}[\x{E0020}-\x{E007F}]*)*)$"#
    )

    private static func isSingleEmoji(_ value: String) -> Bool {
        let whole = NSRange(location: 0, length: value.utf16.count)
        guard whole.length > 0, whole.length <= 32 else { return false }
        // The whole string: `$` alone also matches before a line break at the end.
        return singleEmoji?.rangeOfFirstMatch(in: value, range: whole) == whole
    }
}
