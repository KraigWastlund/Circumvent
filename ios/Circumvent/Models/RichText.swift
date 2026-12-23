import Foundation

/// Formatting of a run of characters. The default value is plain text.
struct RichTextStyle: Hashable, Codable, Sendable {
    enum Size: String, Codable, CaseIterable, Sendable {
        case small, normal, large
    }

    /// Light marker colors, so the text on them is black unless it has its own color.
    enum Highlight: String, Codable, CaseIterable, Sendable {
        case yellow, green, blue, pink, orange

        var rgb: (r: Double, g: Double, b: Double) {
            switch self {
            case .yellow: return (1.00, 0.92, 0.35)
            case .green: return (0.65, 0.93, 0.55)
            case .blue: return (0.60, 0.85, 1.00)
            case .pink: return (1.00, 0.70, 0.85)
            case .orange: return (1.00, 0.77, 0.43)
            }
        }
    }

    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
    var highlight: Highlight?
    /// `#RRGGBB`; nil is the thread's own text color.
    var colorHex: String?
    var size: Size = .normal

    static let plain = RichTextStyle()
}

/// Formatting of a whole line.
struct RichTextParagraph: Hashable, Codable, Sendable {
    enum List: String, Codable, Sendable {
        case none, bullet, number
    }

    enum Alignment: String, Codable, CaseIterable, Sendable {
        case left, center, right
    }

    var list: List = .none
    var alignment: Alignment = .left

    static let plain = RichTextParagraph()
}

/// A message's words with their formatting, as it is edited and shown. Positions are UTF-16
/// offsets, like `NSRange`. List bullets and numbers are drawn, never part of the text, so
/// `text` is always just the words. Pure logic (no UI) so it can be unit tested.
struct RichText: Hashable, Sendable {
    private(set) var units: [UInt16]
    /// One per UTF-16 unit.
    private(set) var styles: [RichTextStyle]
    /// One per line. There is always at least one line, also when the text is empty.
    private(set) var paragraphs: [RichTextParagraph]

    private static let newline: UInt16 = 10

    init(_ text: String = "") {
        units = Array(text.utf16)
        styles = Array(repeating: .plain, count: units.count)
        paragraphs = Array(repeating: .plain, count: units.lazy.filter { $0 == Self.newline }.count + 1)
    }

    var text: String { String(decoding: units, as: UTF16.self) }
    var length: Int { units.count }
    var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var isPlain: Bool {
        hasPlainParagraphs && !styles.contains { $0 != .plain }
    }

    var hasPlainParagraphs: Bool { !paragraphs.contains { $0 != .plain } }

    /// Centered or right-aligned lines need room to be aligned in.
    var needsFullWidth: Bool { paragraphs.contains { $0.alignment != .left } }

    // MARK: Lines and runs

    /// The lines without their line breaks.
    var lineRanges: [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        for (index, unit) in units.enumerated() where unit == Self.newline {
            ranges.append(start..<index)
            start = index + 1
        }
        ranges.append(start..<units.count)
        return ranges
    }

    func lineIndex(at location: Int) -> Int {
        units.prefix(clamped(location)).lazy.filter { $0 == Self.newline }.count
    }

    /// Lines touched by a selection. One that ends right after a line break doesn't count the
    /// next line.
    func lineIndexes(in range: NSRange) -> ClosedRange<Int> {
        let range = clamped(range)
        let first = lineIndex(at: range.lowerBound)
        guard !range.isEmpty else { return first...first }
        return first...max(first, lineIndex(at: range.upperBound - 1))
    }

    /// The number shown in front of each numbered line; nil for other lines. Counting starts
    /// over after any line that isn't numbered.
    var listNumbers: [Int?] {
        var count = 0
        return paragraphs.map { paragraph in
            count = paragraph.list == .number ? count + 1 : 0
            return count > 0 ? count : nil
        }
    }

    /// Stretches of one style inside `range`.
    func runs(in range: Range<Int>) -> [(range: Range<Int>, style: RichTextStyle)] {
        var result: [(range: Range<Int>, style: RichTextStyle)] = []
        var start = range.lowerBound
        while start < range.upperBound {
            var end = start + 1
            while end < range.upperBound, styles[end] == styles[start] { end += 1 }
            result.append((start..<end, styles[start]))
            start = end
        }
        return result
    }

    func string(in range: Range<Int>) -> String {
        String(decoding: units[range], as: UTF16.self)
    }

    // MARK: Formatting

    /// What the whole range has in common, for the state of the formatting buttons.
    func commonStyle(in range: NSRange) -> RichTextStyle {
        let range = clamped(range)
        guard var common = range.isEmpty ? nil : styles[range.lowerBound] else { return .plain }
        for style in styles[range] where style != common {
            common.bold = common.bold && style.bold
            common.italic = common.italic && style.italic
            common.underline = common.underline && style.underline
            common.strikethrough = common.strikethrough && style.strikethrough
            if common.highlight != style.highlight { common.highlight = nil }
            if common.colorHex != style.colorHex { common.colorHex = nil }
            if common.size != style.size { common.size = .normal }
        }
        return common
    }

    /// The style typing continues with at `location`: that of the character before it on the
    /// same line, else the one after it. Nil on an empty line.
    func typingStyle(at location: Int) -> RichTextStyle? {
        let location = clamped(location)
        if location > 0, units[location - 1] != Self.newline { return styles[location - 1] }
        if location < units.count, units[location] != Self.newline { return styles[location] }
        return nil
    }

    mutating func updateStyle(in range: NSRange, _ change: (inout RichTextStyle) -> Void) {
        for index in clamped(range) { change(&styles[index]) }
    }

    mutating func updateParagraphs(in range: NSRange, _ change: (inout RichTextParagraph) -> Void) {
        for index in lineIndexes(in: range) { change(&paragraphs[index]) }
    }

    /// Puts back formatting an undo brought back with its text.
    mutating func setStyle(_ style: RichTextStyle, at index: Int) {
        guard styles.indices.contains(index) else { return }
        styles[index] = style
    }

    // MARK: Text changes

    /// Replaces text. Only the part that really differs gets a new style: that of the text it
    /// replaces, or `style` when it is a pure insertion. New lines continue the line they were
    /// split from. Returns the range that is new.
    @discardableResult
    mutating func replace(_ range: NSRange, with string: String, style: RichTextStyle) -> Range<Int> {
        var old = clamped(range)
        var new = Array(string.utf16)[...]
        while let unit = new.first, !old.isEmpty, units[old.lowerBound] == unit {
            new.removeFirst()
            old = (old.lowerBound + 1)..<old.upperBound
        }
        while let unit = new.last, !old.isEmpty, units[old.upperBound - 1] == unit {
            new.removeLast()
            old = old.lowerBound..<(old.upperBound - 1)
        }
        guard !old.isEmpty || !new.isEmpty else { return old }

        let newStyle = old.isEmpty ? style : styles[old.lowerBound]
        let line = lineIndex(at: old.lowerBound)
        let removedLines = units[old].lazy.filter { $0 == Self.newline }.count
        let addedLines = new.lazy.filter { $0 == Self.newline }.count
        paragraphs.replaceSubrange(
            (line + 1)..<(line + 1 + removedLines),
            with: repeatElement(paragraphs[line], count: addedLines)
        )
        units.replaceSubrange(old, with: new)
        styles.replaceSubrange(old, with: repeatElement(newStyle, count: new.count))
        return old.lowerBound..<(old.lowerBound + new.count)
    }

    /// Takes over text that was changed somewhere else, keeping the formatting of the rest.
    mutating func sync(to text: String) {
        let whole = NSRange(location: 0, length: length)
        // Continue the style at the end of the unchanged beginning.
        let shared = zip(units, text.utf16).prefix { $0 == $1 }.count
        replace(whole, with: text, style: typingStyle(at: shared) ?? .plain)
    }

    /// Without blank space and lines around the text, as messages are sent.
    func trimmed() -> RichText {
        let string = text as NSString
        let content = CharacterSet.whitespacesAndNewlines.inverted
        let first = string.rangeOfCharacter(from: content)
        guard first.location != NSNotFound else { return RichText() }
        let last = string.rangeOfCharacter(from: content, options: .backwards)
        let range = first.location..<(last.location + last.length)
        guard range != 0..<length else { return self }
        var result = RichText()
        result.units = Array(units[range])
        result.styles = Array(styles[range])
        result.paragraphs = Array(paragraphs[lineIndex(at: range.lowerBound)...lineIndex(at: range.upperBound)])
        return result
    }

    private func clamped(_ location: Int) -> Int { min(max(location, 0), units.count) }

    private func clamped(_ range: NSRange) -> Range<Int> {
        let start = clamped(range.location)
        return start..<(start + min(max(range.length, 0), units.count - start))
    }
}

// MARK: - Storage

/// The formatting as saved on a message, next to its plain `text`. Only what differs from
/// plain text is listed.
///
/// In Firestore this is a JSON string in the message's `formatting` field:
/// `{"v":1,"h":"…","r":[{"s":0,"n":5,"b":true}],"p":[{"s":0,"n":2,"l":"bullet"}]}`.
/// `r` are runs of characters (UTF-16 start and length), `p` runs of lines (first line, count).
struct MessageFormatting: Hashable, Codable, Sendable {
    struct Run: Hashable, Codable, Sendable {
        var s: Int
        var n: Int
        var b: Bool?
        var i: Bool?
        var u: Bool?
        var x: Bool?
        /// Highlight name.
        var h: String?
        /// Text color, `#RRGGBB`.
        var c: String?
        /// `small` or `large`.
        var z: String?
    }

    struct Lines: Hashable, Codable, Sendable {
        var s: Int
        var n: Int
        /// `bullet` or `number`.
        var l: String?
        /// `center` or `right`.
        var a: String?
    }

    /// Same limit as `isValidFormatting` in the rules.
    static let maxWireLength = 20_000

    var v = 1
    /// Fingerprint of the text this belongs to. App versions from before formatting change
    /// only the text when they edit a message, which would leave this on the wrong words.
    var h: String
    var r: [Run] = []
    var p: [Lines] = []

    init?(wire: Any?) {
        guard let string = wire as? String, string.utf8.count <= Self.maxWireLength,
              let value = try? JSONDecoder().decode(Self.self, from: Data(string.utf8)),
              value.v == 1 else { return nil }
        self = value
    }

    /// Nil when nothing is formatted.
    init?(_ richText: RichText) {
        guard !richText.isPlain else { return nil }
        h = Self.fingerprint(richText.text)
        for run in richText.runs(in: 0..<richText.length) where run.style != .plain {
            let style = run.style
            r.append(Run(
                s: run.range.lowerBound,
                n: run.range.count,
                b: style.bold ? true : nil,
                i: style.italic ? true : nil,
                u: style.underline ? true : nil,
                x: style.strikethrough ? true : nil,
                h: style.highlight?.rawValue,
                c: style.colorHex,
                z: style.size == .normal ? nil : style.size.rawValue
            ))
        }
        for (index, paragraph) in richText.paragraphs.enumerated() where paragraph != .plain {
            let list = paragraph.list == .none ? nil : paragraph.list.rawValue
            let alignment = paragraph.alignment == .left ? nil : paragraph.alignment.rawValue
            if let last = p.last, last.s + last.n == index, last.l == list, last.a == alignment {
                p[p.count - 1].n += 1
            } else {
                p.append(Lines(s: index, n: 1, l: list, a: alignment))
            }
        }
    }

    var wireString: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    var isTooLong: Bool { (wireString?.utf8.count ?? 0) > Self.maxWireLength }

    static func fingerprint(_ text: String) -> String {
        String(StickyNote.stableHash(text), radix: 16)
    }
}

extension RichText {
    /// Plain when the formatting is missing or belongs to another text. Anything in it that
    /// isn't understood or doesn't fit the text is skipped: it comes from other devices.
    init(text: String, formatting: MessageFormatting?) {
        self.init(text)
        guard let formatting, formatting.h == MessageFormatting.fingerprint(text) else { return }
        for run in formatting.r {
            guard let range = Self.validRange(start: run.s, count: run.n, limit: length) else { continue }
            var style = RichTextStyle()
            style.bold = run.b ?? false
            style.italic = run.i ?? false
            style.underline = run.u ?? false
            style.strikethrough = run.x ?? false
            style.highlight = run.h.flatMap(RichTextStyle.Highlight.init(rawValue:))
            style.colorHex = run.c.flatMap { ProfileBubbleColors.rgb($0) == nil ? nil : $0 }
            style.size = run.z.flatMap(RichTextStyle.Size.init(rawValue:)) ?? .normal
            for index in range { styles[index] = style }
        }
        // Never split a character that takes two units.
        for index in units.indices.dropFirst() where UTF16.isTrailSurrogate(units[index]) {
            styles[index] = styles[index - 1]
        }
        for lines in formatting.p {
            guard let range = Self.validRange(start: lines.s, count: lines.n, limit: paragraphs.count) else { continue }
            let paragraph = RichTextParagraph(
                list: lines.l.flatMap(RichTextParagraph.List.init(rawValue:)) ?? .none,
                alignment: lines.a.flatMap(RichTextParagraph.Alignment.init(rawValue:)) ?? .left
            )
            for index in range { paragraphs[index] = paragraph }
        }
    }

    private static func validRange(start: Int, count: Int, limit: Int) -> Range<Int>? {
        guard start >= 0, count > 0, start <= limit, count <= limit - start else { return nil }
        return start..<(start + count)
    }
}
