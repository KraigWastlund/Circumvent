import Foundation

enum GifSearchError: LocalizedError, Equatable {
    case rateLimited
    case unavailable

    var errorDescription: String? {
        switch self {
        case .rateLimited: return "Too many GIF searches right now. Try again in a little while."
        case .unavailable: return "Couldn't load GIFs. Check your connection and try again."
        }
    }
}

/// KLIPY's GIF API. KLIPY requires requests to come straight from the app, results to be
/// shown in the order returned, and media to be loaded from the URLs it returns.
/// No user id is sent: KLIPY's `customer_id` is optional.
struct KlipyClient {
    static let perPage = 24

    let apiKey: String
    var session: URLSession = .shared

    /// nil until a key is in Info.plist (`KlipyAPIKey`); the GIF button is hidden then.
    static let shared: KlipyClient? = {
        let key = (Bundle.main.object(forInfoDictionaryKey: "KlipyAPIKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return key.isEmpty ? nil : KlipyClient(apiKey: key)
    }()

    /// Trending when `query` is blank, else a search. `page` starts at 1.
    func page(query: String, page: Int) async throws -> GifPage {
        guard let url = Self.url(apiKey: apiKey, query: query, page: page) else {
            throw GifSearchError.unavailable
        }
        do {
            let (data, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 429 { throw GifSearchError.rateLimited }
            guard status == 200 else { throw GifSearchError.unavailable }
            return try KlipyResponse.decode(data)
        } catch let error as GifSearchError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw GifSearchError.unavailable
        }
    }

    /// Tells KLIPY which GIF was sent, which improves its results. Best effort.
    func reportShare(slug: String, query: String) async {
        guard let url = Self.endpoint(apiKey: apiKey, path: ["share", slug]) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["q": query])
        _ = try? await session.data(for: request)
    }

    static func url(apiKey: String, query: String, page: Int) -> URL? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = endpoint(apiKey: apiKey, path: [query.isEmpty ? "trending" : "search"]),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var items = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "per_page", value: String(perPage)),
            // Family app: KLIPY's strictest filter.
            URLQueryItem(name: "content_filter", value: "high"),
            URLQueryItem(name: "format_filter", value: "gif")
        ]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        components.queryItems = items
        // URLComponents leaves "+" unescaped, which servers read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    private static func endpoint(apiKey: String, path: [String]) -> URL? {
        URL(string: "https://api.klipy.com/api/v1").map { base in
            ([apiKey, "gifs"] + path).reduce(base) { $0.appendingPathComponent($1) }
        }
    }
}
