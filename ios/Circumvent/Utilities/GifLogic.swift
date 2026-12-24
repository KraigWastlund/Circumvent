import Foundation

/// A GIF on a message. The file stays on KLIPY's servers; the message only points to it.
struct GifAttachment: Codable, Equatable, Hashable, Sendable {
    var url: String
    var width: Int
    var height: Int
    /// KLIPY's description, read aloud by VoiceOver.
    var title: String?
}

/// GIF messages: what they look like in Firestore. Pure logic so it can be unit tested.
///
/// A GIF goes out as a text message that says "GIF" plus a `gif` map. App versions from
/// before GIFs ignore the map and show the text. (They drop message types they don't know,
/// so a new type would make the message invisible there.)
/// Mirrors `isValidGif` in `firebase/firestore.rules`.
enum GifMessage {
    static let fallbackText = "GIF"
    static let field = "gif"
    static let maxURLLength = 1000
    static let maxTitleLength = 200
    static let maxDimension = 20000

    /// Only https files on KLIPY's own hosts, so a message can't make phones load anything else.
    static func isAllowedURL(_ string: String) -> Bool {
        string.count <= maxURLLength
            && string.range(of: #"^https://[a-z0-9-]+[.]klipy[.]com/[!-~]+$"#, options: .regularExpression) != nil
    }

    /// The `gif` map for the message document.
    static func fields(for gif: GifAttachment) -> [String: Any] {
        var fields: [String: Any] = ["url": gif.url, "width": gif.width, "height": gif.height]
        if let title = gif.title { fields["title"] = title }
        return fields
    }

    static func decode(_ value: Any?) -> GifAttachment? {
        guard let map = value as? [String: Any],
              let url = map["url"] as? String, isAllowedURL(url),
              let width = FirestoreMapper.int(from: map["width"]), (1...maxDimension).contains(width),
              let height = FirestoreMapper.int(from: map["height"]), (1...maxDimension).contains(height)
        else { return nil }
        return GifAttachment(url: url, width: width, height: height, title: map["title"] as? String)
    }
}

/// One GIF in the picker.
struct GifResult: Identifiable, Equatable, Sendable {
    /// KLIPY's slug.
    var id: String
    /// Small file for the picker grid.
    var preview: GifAttachment
    /// Larger file that is sent.
    var full: GifAttachment
}

struct GifPage: Equatable, Sendable {
    var results: [GifResult]
    var hasNext: Bool
}

/// KLIPY's trending and search responses. https://docs.klipy.com/gifs-api
enum KlipyResponse {
    private struct Body: Decodable {
        let data: Page
    }

    private struct Page: Decodable {
        let data: [Lenient<Item>]
        let has_next: Bool?
    }

    /// An entry of a kind this app can't show (or a malformed one) doesn't fail the whole page.
    private struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    private struct Item: Decodable {
        let slug: String
        let title: String?
        let file: [String: Lenient<Formats>]
    }

    private struct Formats: Decodable {
        let gif: File?
    }

    private struct File: Decodable {
        let url: String
        let width: Int
        let height: Int
    }

    static func decode(_ data: Data) throws -> GifPage {
        let page = try JSONDecoder().decode(Body.self, from: data).data
        return GifPage(results: page.data.compactMap { $0.value.flatMap(result) }, hasNext: page.has_next ?? false)
    }

    private static func result(_ item: Item) -> GifResult? {
        let trimmed = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = trimmed.isEmpty ? nil : String(trimmed.prefix(GifMessage.maxTitleLength / 2))
        func attachment(_ sizes: [String]) -> GifAttachment? {
            for size in sizes {
                guard let file = item.file[size]?.value?.gif,
                      GifMessage.isAllowedURL(file.url),
                      (1...GifMessage.maxDimension).contains(file.width),
                      (1...GifMessage.maxDimension).contains(file.height) else { continue }
                return GifAttachment(url: file.url, width: file.width, height: file.height, title: title)
            }
            return nil
        }
        guard let full = attachment(["md", "hd", "sm", "xs"]),
              let preview = attachment(["sm", "xs", "md", "hd"]) else { return nil }
        return GifResult(id: item.slug, preview: preview, full: full)
    }
}

enum GifGrid {
    /// Splits results into two columns: each next GIF goes to the shorter one, so KLIPY's
    /// order is kept from top to bottom.
    static func columns(_ results: [GifResult]) -> (left: [GifResult], right: [GifResult]) {
        var left: [GifResult] = [], right: [GifResult] = []
        var leftHeight = 0.0, rightHeight = 0.0
        for result in results {
            let height = Double(result.preview.height) / Double(result.preview.width)
            if leftHeight <= rightHeight {
                left.append(result)
                leftHeight += height
            } else {
                right.append(result)
                rightHeight += height
            }
        }
        return (left, right)
    }
}
