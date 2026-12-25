import Foundation

/// Someone who can be mentioned: another member of the chat.
struct MentionCandidate: Identifiable, Equatable, Sendable {
    let uid: String
    /// The name shown in the chat.
    let name: String
    /// Their other full names: the Display Name and regular name behind the one shown here.
    var otherNames: [String] = []
    /// First word of the regular name, when it has more than one. Not of a Display Name: that
    /// can be "The Boss", which would make every "the" a mention.
    var firstName: String?
    var colorHex: String = AvatarPalette.colors[0]
    var photoURL: String?

    var id: String { uid }

    var allNames: [String] { [name] + otherNames + (firstName.map { [$0] } ?? []) }
}

extension MentionCandidate {
    /// - Parameter shownName: The name to show in the chat.
    init(profile: PublicProfile, shownName: String) {
        let regular = MessageMentions.trimmed(profile.displayName)
        let words = regular.split(whereSeparator: \.isWhitespace)
        var others: [String] = []
        for name in [ChatDisplayName.clean(profile.chatDisplayName), regular].compactMap({ $0 })
        where !name.isEmpty && name != shownName && !others.contains(name) {
            others.append(name)
        }
        self.init(
            uid: profile.uid, name: shownName, otherNames: others,
            firstName: words.count > 1 ? words.first.map(String.init) : nil,
            colorHex: profile.avatarColor, photoURL: profile.photoURL
        )
    }
}

/// Mentions in a message: someone's name, with or without an @ before it. Pure logic (no
/// Firebase / SwiftUI) so it can be unit tested.
///
/// It works the same whether the name was picked from the suggestions or typed out. When a
/// message is sent, `mentions` on it lists who was mentioned (uid -> the name as written in the
/// text). The onMessageCreated Cloud Function notifies those people even if they muted the chat,
/// and the thread highlights the names. The message box highlights them by the same rules, so
/// what stands out while typing is what is sent. The Android app follows the same rules.
enum MessageMentions {
    /// Firestore field; `firebase/firestore.rules` checks its shape.
    static let field = "mentions"

    /// A mention being typed.
    struct Query: Equatable, Sendable {
        /// From the @, or without one the start of the name, to the cursor.
        let range: NSRange
        /// The name so far, without the @.
        let text: String
        var hasAt = true
    }

    /// A name in a text.
    struct Match: Equatable, Sendable {
        /// UTF-16 offsets, including the @ if there is one.
        let range: Range<Int>
        /// As written, without the @.
        let name: String
        let hasAt: Bool

        /// How the user's wish to keep it as plain text is remembered.
        var key: String { MessageMentions.key(name, hasAt: hasAt) }
    }

    static func key(_ name: String, hasAt: Bool) -> String { (hasAt ? "@" : "") + name.lowercased() }

    // MARK: Typing

    /// Without an @, this much of a name must be typed before it is suggested, so that ordinary
    /// words don't keep bringing up the suggestions.
    private static let minPlainLength = 3

    /// Longest display name the rules allow.
    private static let maxNameLength = 40

    /// The mention the cursor is in, or nil when there is none.
    static func query(in text: String, selection: NSRange) -> Query? {
        let string = text as NSString
        guard selection.length == 0, selection.location <= string.length else { return nil }
        let start = max(0, selection.location - maxNameLength - 1)
        let at = string.range(
            of: "@", options: .backwards, range: NSRange(location: start, length: selection.location - start)
        )
        guard at.location != NSNotFound, !hasLetterOrDigit(in: string, before: at.location) else { return nil }
        let typed = NSRange(location: NSMaxRange(at), length: selection.location - NSMaxRange(at))
        guard string.rangeOfCharacter(from: .newlines, range: typed).location == NSNotFound else { return nil }
        return Query(
            range: NSRange(location: at.location, length: selection.location - at.location),
            text: string.substring(with: typed)
        )
    }

    /// The same, or else the start of someone's name without an @.
    ///
    /// - Parameter plain: Names to keep as plain text, by `Match.key`.
    static func query(
        in text: String, selection: NSRange, people: [MentionCandidate], plain: Set<String> = []
    ) -> Query? {
        let withAt = query(in: text, selection: selection)
        guard !people.isEmpty, suggestions(for: withAt, people: people).isEmpty else { return withAt }
        return plainQuery(in: text as NSString, selection: selection, people: people, plain: plain)
    }

    private static func plainQuery(
        in string: NSString, selection: NSRange, people: [MentionCandidate], plain: Set<String>
    ) -> Query? {
        let cursor = selection.location
        guard selection.length == 0, cursor <= string.length, cursor > 0,
              hasLetterOrDigit(in: string, before: cursor), !hasLetterOrDigit(in: string, at: cursor)
        else { return nil }
        // The longest start of a name that ends at the cursor.
        for start in max(0, cursor - maxNameLength)..<cursor where canStartPlainQuery(in: string, at: start) {
            let range = NSRange(location: start, length: cursor - start)
            let found = Query(range: range, text: string.substring(with: range), hasAt: false)
            guard range.length >= minPlainLength else { return nil }
            let matching = suggestions(for: found, people: people)
            guard !matching.isEmpty else { continue }
            // Nothing to pick when it already is a mention, or was made plain text on purpose.
            guard !plain.contains(key(found.text, hasAt: false)),
                  Set(matching.map(\.uid)) != Set(uids(named: found.text, people: people)) else { return nil }
            return found
        }
        return nil
    }

    private static func canStartPlainQuery(in string: NSString, at location: Int) -> Bool {
        guard hasLetterOrDigit(in: string, at: location) else { return false }
        guard location > 0 else { return true }
        guard let before = UnicodeScalar(string.character(at: location - 1)) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(before) || "([\"'\u{201C}\u{2018}*".unicodeScalars.contains(before)
    }

    /// People whose name, or after an @ a later word of it, starts with what was typed. Those whose whole
    /// name starts with it come first; otherwise the order stays.
    static func suggestions(for query: Query?, people: [MentionCandidate]) -> [MentionCandidate] {
        guard let typed = query?.text else { return [] }
        guard !typed.isEmpty else { return people }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
        let first = people.filter { person in
            person.allNames.contains { $0.range(of: typed, options: options) != nil }
        }
        guard query?.hasAt == true else { return first }
        let others = people.filter { person in
            !first.contains(person) && ([person.name] + person.otherNames).contains { name in
                name.indices.contains { index in
                    index > name.startIndex
                        && name[name.index(before: index)].isWhitespace
                        && name.range(of: typed, options: options, range: index..<name.endIndex) != nil
                }
            }
        }
        return first + others
    }

    // MARK: Finding

    /// Every place where one of `names` stands as whole words, in the order of the text. Of
    /// names that overlap, the first and then the longest wins.
    static func matches(in text: String, names: [String]) -> [Match] {
        let string = text as NSString
        var found: [Match] = []
        for name in Set(names.map { $0.lowercased() }) where !name.isEmpty {
            var position = 0
            while position < string.length {
                let range = string.range(
                    of: name, options: .caseInsensitive,
                    range: NSRange(location: position, length: string.length - position)
                )
                guard range.location != NSNotFound, range.length > 0 else { break }
                position = NSMaxRange(range)
                if let match = match(in: string, at: range) { found.append(match) }
            }
        }
        guard !found.isEmpty else { return [] }
        // A name in an address (ann.com, example.com/@Ann) belongs to the address.
        let links = MessageLinks.links(in: text).map(\.range)
        found.removeAll { match in
            links.contains { link in
                match.hasAt
                    ? link.lowerBound < match.range.lowerBound && link.contains(match.range.lowerBound)
                    : link.overlaps(match.range)
            }
        }
        found.sort {
            ($0.range.lowerBound, -$0.range.count) < ($1.range.lowerBound, -$1.range.count)
        }
        var result: [Match] = []
        for match in found where match.range.lowerBound >= result.last?.range.upperBound ?? 0 {
            result.append(match)
        }
        return result
    }

    private static func match(in string: NSString, at range: NSRange) -> Match? {
        let start = range.location
        let end = NSMaxRange(range)
        guard !hasLetterOrDigit(in: string, at: end) else { return nil }
        let name = string.substring(with: range)
        if start > 0, string.character(at: start - 1) == at {
            guard !hasLetterOrDigit(in: string, before: start - 1) else { return nil }
            return Match(range: start - 1..<end, name: name, hasAt: true)
        }
        // Without an @, one letter is too little, and "Ann-Marie", "#ann" and "ann@" aren't Ann.
        guard name.count > 1, !hasLetterOrDigit(in: string, before: start),
              start == 0 || string.character(at: start - 1) != hash,
              end == string.length || string.character(at: end) != at,
              !(start > 1 && joiners.contains(string.character(at: start - 1))
                  && hasLetterOrDigit(in: string, before: start - 1)),
              !(end < string.length && joiners.contains(string.character(at: end))
                  && hasLetterOrDigit(in: string, at: end + 1))
        else { return nil }
        return Match(range: start..<end, name: name, hasAt: false)
    }

    private static let at = unichar(UInt8(ascii: "@"))
    private static let hash = unichar(UInt8(ascii: "#"))
    private static let joiners: Set<unichar> = [unichar(UInt8(ascii: "-")), unichar(UInt8(ascii: "_"))]

    /// What to highlight for the `names` of a message's `mentions`. A name that stands after an @
    /// somewhere is only highlighted there: in "Will you ask @Will" the first word is no name.
    static func ranges(in text: String, names: [String]) -> [Range<Int>] {
        highlighted(in: text, names: names).map(\.range)
    }

    private static func highlighted(in text: String, names: [String]) -> [Match] {
        let matches = matches(in: text, names: names)
        let withAt = Set(matches.filter(\.hasAt).map { $0.name.lowercased() })
        return matches.filter { $0.hasAt || !withAt.contains($0.name.lowercased()) }
    }

    /// Who is mentioned in `text`, with the name as it is written there.
    ///
    /// - Parameter plain: Names to keep as plain text, by `Match.key`.
    static func mentioned(
        in text: String, people: [MentionCandidate], plain: Set<String> = []
    ) -> [String: String] {
        guard !people.isEmpty else { return [:] }
        let matches = matches(in: text, names: people.flatMap(\.allNames).map(trimmed))
            .filter { !plain.contains($0.key) }
        var result: [String: String] = [:]
        // One name per person; one with an @ is the surest.
        for match in matches.filter(\.hasAt) + matches.filter({ !$0.hasAt }) {
            for uid in uids(named: match.name, people: people) where result[uid] == nil {
                result[uid] = match.name
            }
        }
        return result
    }

    /// The names that stand out in the message box: what everyone will see once it is sent.
    static func highlights(
        in text: String, people: [MentionCandidate], plain: Set<String> = []
    ) -> [Match] {
        let mentions = mentioned(in: text, people: people, plain: plain)
        return mentions.isEmpty ? [] : highlighted(in: text, names: Array(mentions.values))
    }

    /// Who is meant by a full name. Everyone who is shown with that name in the chat; else the
    /// one person who has it as another full name, or as a first name. A first name that several
    /// people have means nobody.
    static func uids(named written: String, people: [MentionCandidate]) -> [String] {
        func isWritten(_ name: String) -> Bool {
            trimmed(name).compare(written, options: .caseInsensitive) == .orderedSame
        }
        let shown = people.filter { isWritten($0.name) }
        if !shown.isEmpty { return shown.map(\.uid) }
        let others = people.filter { $0.otherNames.contains(where: isWritten) }
        if !others.isEmpty { return others.count == 1 ? [others[0].uid] : [] }
        let first = people.filter { $0.firstName.map(isWritten) == true }
        return first.count == 1 ? [first[0].uid] : []
    }

    // MARK: Keeping a name as plain text

    /// What to remember to keep `match` as plain text. A plain name typed later with an @ is a
    /// mention again, but not the other way around.
    static func plainKeys(for match: Match) -> Set<String> {
        [match.key, key(match.name, hasAt: false)]
    }

    /// Forgets names that are gone from the text. One that is being deleted or typed again right
    /// before the cursor isn't gone yet.
    static func stillPlain(_ plain: Set<String>, in text: String, cursor: Int) -> Set<String> {
        guard !plain.isEmpty else { return [] }
        let string = text as NSString
        let typed = string.substring(to: min(max(cursor, 0), string.length)).lowercased()
        return plain.filter { key in
            if text.range(of: key, options: .caseInsensitive) != nil { return true }
            return key.indices.dropFirst().contains { end in
                let part = key[..<end]
                guard typed.hasSuffix(part) else { return false }
                return typed.dropLast(part.count).last.map { !$0.isLetter && !$0.isNumber } ?? true
            }
        }
    }

    /// Skips anything that isn't a name: it comes from other devices.
    static func decode(_ value: Any?) -> [String: String] {
        guard let raw = value as? [String: Any] else { return [:] }
        return raw.compactMapValues { $0 as? String }.filter { !$0.value.isEmpty }
    }

    static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Word boundaries

    private static func hasLetterOrDigit(in string: NSString, before location: Int) -> Bool {
        location > 0 && hasLetterOrDigit(in: string, at: location - 1)
    }

    private static func hasLetterOrDigit(in string: NSString, at location: Int) -> Bool {
        guard location < string.length else { return false }
        let character = string.substring(with: string.rangeOfComposedCharacterSequence(at: location))
        return character.unicodeScalars.first.map(CharacterSet.alphanumerics.contains) ?? false
    }
}
