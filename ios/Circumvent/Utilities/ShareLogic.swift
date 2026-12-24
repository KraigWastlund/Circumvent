import Foundation
import UniformTypeIdentifiers

/// What the share extension makes of the things another app hands it. Pure logic (no Firebase /
/// SwiftUI) so it can be unit tested.
enum ShareLogic {
    enum Kind: Equatable {
        case media(MediaKind)
        case link
        case text
    }

    /// Same limit as `MessageEditing.maxLength`.
    static let maxTextLength = 4000

    /// What to send an item as, and which of its types to load; nil when it can't be sent, like
    /// a PDF. A photo that also comes with a link is the photo.
    static func kind(ofTypes identifiers: [String]) -> (kind: Kind, type: String)? {
        let types = identifiers.compactMap { id in UTType(id).map { (id: id, type: $0) } }
        func first(_ matches: (UTType) -> Bool) -> String? { types.first { matches($0.type) }?.id }

        if let id = first({ $0.conforms(to: .movie) }) { return (.media(.video), id) }
        if let id = first({ $0.conforms(to: .image) }) { return (.media(.image), id) }
        // Any other file, also a text file, would arrive as something else than what was shared.
        if first({ $0.conforms(to: .fileURL) }) != nil { return nil }
        if let id = first({ $0.conforms(to: .url) }) { return (.link, id) }
        if let id = first({ $0.conforms(to: .plainText) }) { return (.text, id) }
        return nil
    }

    /// The message to start with: shared text, then links that aren't already in it.
    static func message(texts: [String], links: [String]) -> String {
        var parts: [String] = []
        for part in texts + links {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !parts.contains(where: { $0.contains(trimmed) }) else { continue }
            parts.append(trimmed)
        }
        return parts.joined(separator: "\n")
    }

    static func limitText(for text: String) -> String? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > maxTextLength
            ? "Messages can be up to \(maxTextLength) characters." : nil
    }

    /// "Sending photo…", or "Sending photo 2 of 3…" ("item" when photos and videos are mixed).
    static func progressLabel(kinds: [MediaKind], index: Int) -> String {
        guard kinds.count > 1 else { return "Sending \(kinds.first?.noun ?? "message")…" }
        let noun = Set(kinds).count == 1 ? kinds[0].noun : "item"
        return "Sending \(noun) \(index + 1) of \(kinds.count)…"
    }

    /// Shown when some things can't be sent at all. `reasons` has one entry for each.
    static func skippedText(reasons: [String], total: Int) -> String {
        let unique = reasons.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let why = unique.joined(separator: " ")
        if total == 1 { return why }
        return "\(reasons.count) of \(total) couldn't be sent. \(why)"
    }

    static func matches(title: String, search: String) -> Bool {
        let search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return search.isEmpty || title.localizedStandardContains(search)
    }
}
