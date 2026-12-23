import Foundation

/// A web address, email address or phone number found in a message's words.
struct MessageLink: Equatable, Sendable {
    /// UTF-16 offsets, like the rest of `RichText`.
    let range: Range<Int>
    let url: URL
}

enum MessageLinks {
    private final class Entry {
        let links: [MessageLink]
        init(_ links: [MessageLink]) { self.links = links }
    }

    /// Rows are redrawn often, and detecting is slow compared to looking up.
    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 500
        return cache
    }()

    private static let detector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType([.link, .phoneNumber]).rawValue
    )

    /// Messages come from other people, so nothing that opens some other app.
    private static let schemes: Set<String> = ["http", "https", "mailto"]

    /// In the order of the text, never overlapping.
    static func links(in text: String) -> [MessageLink] {
        let key = text as NSString
        if let entry = cache.object(forKey: key) { return entry.links }
        let links = detect(in: key)
        cache.setObject(Entry(links), forKey: key)
        return links
    }

    private static func detect(in text: NSString) -> [MessageLink] {
        guard let detector else { return [] }
        let matches = detector.matches(in: text as String, range: NSRange(location: 0, length: text.length))
        return matches.compactMap { match in
            guard let range = Range(match.range), !range.isEmpty,
                  // Numbers on separate lines are not one phone number.
                  text.rangeOfCharacter(from: .newlines, range: match.range).location == NSNotFound
            else { return nil }
            let url: URL?
            if match.resultType == .phoneNumber {
                url = match.phoneNumber.flatMap(phoneURL)
            } else {
                url = match.url.flatMap { schemes.contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            }
            return url.map { MessageLink(range: range, url: $0) }
        }
    }

    /// iOS asks before it calls a `tel:` address.
    static func phoneURL(_ number: String) -> URL? {
        var main = number
        var phoneExtension = ""
        if let found = number.range(
            of: #"\s*(?:extension|ext\.?|x|#)\s*\d+\s*$"#, options: [.regularExpression, .caseInsensitive]
        ) {
            main = String(number[..<found.lowerBound])
            phoneExtension = dialable(String(number[found]).filter(\.isNumber))
        }
        let digits = dialable(main)
        guard digits.contains(where: \.isNumber) else { return nil }
        let plus = main.first { !$0.isWhitespace && $0 != "(" } == "+" ? "+" : ""
        // A comma waits for the call to be answered.
        return URL(string: "tel:" + plus + digits + (phoneExtension.isEmpty ? "" : "," + phoneExtension))
    }

    /// Only digits; letters as on a phone's keys (1-800-FLOWERS).
    private static func dialable(_ string: String) -> String {
        let keys = ["ABC": "2", "DEF": "3", "GHI": "4", "JKL": "5", "MNO": "6", "PQRS": "7", "TUV": "8", "WXYZ": "9"]
        return string.uppercased().compactMap { character -> String? in
            if let digit = character.wholeNumberValue, (0...9).contains(digit) { return String(digit) }
            return keys.first { $0.key.contains(character) }?.value
        }.joined()
    }
}
