import Foundation

/// Someone who can be mentioned: another member of the chat.
struct MentionCandidate: Identifiable, Equatable, Sendable {
    let uid: String
    let name: String
    var colorHex: String = AvatarPalette.colors[0]
    var photoURL: String?

    var id: String { uid }
}

/// "@Name" in a message. Pure logic (no Firebase / SwiftUI) so it can be unit tested.
///
/// A mention is just the person's name after an @ in the text, so it works the same whether it
/// was picked from the suggestions or typed out. When a message is sent, `mentions` on it lists
/// who was mentioned (uid -> the name as written in the text). The onMessageCreated Cloud
/// Function notifies those people even if they muted the chat, and the thread highlights the names.
enum MessageMentions {
    /// Firestore field; `firebase/firestore.rules` checks its shape.
    static let field = "mentions"

    /// A mention being typed.
    struct Query: Equatable, Sendable {
        /// From the @ to the cursor.
        let range: NSRange
        /// What comes after the @.
        let text: String
    }

    // MARK: Typing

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

    /// People whose name, or a later word of it, starts with what was typed. Those whose whole
    /// name starts with it come first; otherwise the order stays.
    static func suggestions(for query: Query?, people: [MentionCandidate]) -> [MentionCandidate] {
        guard let typed = query?.text else { return [] }
        guard !typed.isEmpty else { return people }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
        let first = people.filter { $0.name.range(of: typed, options: options) != nil }
        let others = people.filter { person in
            !first.contains(person) && person.name.indices.contains { index in
                index > person.name.startIndex
                    && person.name[person.name.index(before: index)].isWhitespace
                    && person.name.range(of: typed, options: options, range: index..<person.name.endIndex) != nil
            }
        }
        return first + others
    }

    // MARK: Finding

    /// Where one of `names` stands after an @, in the order of the text. UTF-16 offsets that
    /// include the @. Of names that start the same, the longest wins.
    static func ranges(in text: String, names: [String]) -> [Range<Int>] {
        let names = names.filter { !$0.isEmpty }
        let string = text as NSString
        guard !names.isEmpty, string.range(of: "@").location != NSNotFound else { return [] }
        // An @ further inside an address (example.com/@Kraig) belongs to the address.
        let links = MessageLinks.links(in: text)
        var result: [Range<Int>] = []
        var position = 0
        while position < string.length {
            let at = string.range(of: "@", range: NSRange(location: position, length: string.length - position))
            guard at.location != NSNotFound else { break }
            let start = NSMaxRange(at)
            position = start
            guard !hasLetterOrDigit(in: string, before: at.location),
                  !links.contains(where: { $0.range.lowerBound < at.location && $0.range.contains(at.location) })
            else { continue }
            let rest = NSRange(location: start, length: string.length - start)
            let end = names.compactMap { name -> Int? in
                let found = string.range(of: name, options: [.caseInsensitive, .anchored], range: rest)
                guard found.location != NSNotFound, found.length > 0,
                      !hasLetterOrDigit(in: string, at: NSMaxRange(found)) else { return nil }
                return NSMaxRange(found)
            }.max()
            if let end {
                result.append(at.location..<end)
                position = end
            }
        }
        return result
    }

    /// Who is mentioned in `text`, with the name as it is written there. People with the same
    /// name are all mentioned.
    static func mentioned(in text: String, people: [MentionCandidate]) -> [String: String] {
        let names = people.map { trimmed($0.name) }
        var result: [String: String] = [:]
        for range in ranges(in: text, names: names) {
            let written = (text as NSString).substring(
                with: NSRange(location: range.lowerBound + 1, length: range.count - 1)
            )
            for (person, name) in zip(people, names)
            where result[person.uid] == nil && name.compare(written, options: .caseInsensitive) == .orderedSame {
                result[person.uid] = written
            }
        }
        return result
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
