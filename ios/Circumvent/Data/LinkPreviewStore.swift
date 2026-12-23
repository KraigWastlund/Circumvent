import CryptoKit
import Foundation
import ImageIO
import LinkPresentation
import Observation
import UIKit
import UniformTypeIdentifiers

/// What a link's card shows. Compared by identity: a loaded preview never changes.
final class LinkPreview: Sendable {
    struct Content: Codable, Equatable, Sendable {
        var title: String?
        /// Where the link led; the card shows its site.
        var url: URL
        /// JPEG or PNG, already scaled down.
        var imageData: Data?
        /// The picture is the site's icon, not a picture of the page.
        var imageIsIcon = false
    }

    let content: Content
    let image: UIImage?

    /// nil when there is nothing worth a card: an icon alone says no more than the link does.
    init?(_ content: Content) {
        var content = content
        content.title = content.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.title?.isEmpty == true { content.title = nil }
        let image = content.imageData.flatMap(UIImage.init(data:))
        guard content.title != nil || (image != nil && !content.imageIsIcon) else { return nil }
        self.content = content
        self.image = image
    }

    /// Only a title, site and picture, so the card never plays a page's video.
    var metadata: LPLinkMetadata {
        let metadata = LPLinkMetadata()
        metadata.originalURL = content.url
        metadata.url = content.url
        metadata.title = content.title
        if let image {
            let provider = NSItemProvider(object: image)
            if content.imageIsIcon { metadata.iconProvider = provider } else { metadata.imageProvider = provider }
        }
        return metadata
    }
}

enum LinkPreviewRules {
    /// The first web link in a message that may get a card.
    static func url(in text: String) -> URL? {
        MessageLinks.links(in: text).lazy.map(\.url).first(where: canPreview)
    }

    /// Previews load without a tap and messages come from other people, so nothing that
    /// could reach a device on the reader's own network.
    static func canPreview(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil,
              var host = url.host()?.lowercased() else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        // An IP address has no name at the end.
        guard labels.count > 1, let last = labels.last, last.first?.isLetter == true,
              !host.contains(":") else { return false }
        return !["local", "localhost", "internal", "lan", "home", "arpa"].contains(String(last))
    }

    /// iOS blocks plain http, and "www.example.com" in a message counts as http.
    static func fetchURL(for url: URL) -> URL {
        guard url.scheme?.lowercased() == "http",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        return components.url ?? url
    }
}

/// Link previews, loaded on this device and kept in memory and in the Caches folder, so
/// scrolling or reopening a chat doesn't load them again.
@MainActor
final class LinkPreviewStore {
    static let shared = LinkPreviewStore()

    /// One link's preview. Views that read `preview` update when it arrives.
    @MainActor
    @Observable
    final class Entry {
        let url: URL
        fileprivate(set) var preview: LinkPreview?
        @ObservationIgnored fileprivate var loading: Task<Void, Never>?
        @ObservationIgnored fileprivate var retryAt = Date.distantPast

        fileprivate init(url: URL, preview: LinkPreview?) {
            self.url = url
            self.preview = preview
        }
    }

    /// A page without a preview, or one that didn't load, is left alone this long.
    static let retryDelay: TimeInterval = 10 * 60
    /// Files are dropped after this, which also refreshes the preview.
    static let maxFileAge: TimeInterval = 30 * 24 * 60 * 60

    private let entries = NSCache<NSURL, Entry>()
    private let directory: URL
    private let fetch: (URL) async -> LinkPreview.Content?
    /// Changes on sign-out, so a load still under way then isn't saved.
    private var generation = 0

    init(
        directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LinkPreviews", isDirectory: true),
        fetch: @escaping (URL) async -> LinkPreview.Content? = LinkPreviewFetcher.fetch
    ) {
        self.directory = directory
        self.fetch = fetch
        entries.countLimit = 60
        Self.removeOldFiles(in: directory)
    }

    /// Reads a saved preview right here rather than later, so a row has its full height
    /// from the start and the thread doesn't jump. The files are small.
    func entry(for url: URL) -> Entry {
        if let entry = entries.object(forKey: url as NSURL) { return entry }
        let saved = (try? Data(contentsOf: fileURL(for: url)))
            .flatMap { try? PropertyListDecoder().decode(LinkPreview.Content.self, from: $0) }
        let entry = Entry(url: url, preview: saved.flatMap(LinkPreview.init))
        entries.setObject(entry, forKey: url as NSURL)
        return entry
    }

    /// Loads the preview unless it is there, on its way, or failed recently. Keeps going
    /// when the row that asked scrolls away.
    @discardableResult
    func load(_ entry: Entry, now: Date = Date()) -> Task<Void, Never>? {
        if let loading = entry.loading { return loading }
        guard entry.preview == nil, now >= entry.retryAt else { return nil }
        let generation = generation
        let task = Task {
            let content = await fetch(LinkPreviewRules.fetchURL(for: entry.url))
            entry.loading = nil
            guard generation == self.generation else { return }
            guard let content, let preview = LinkPreview(content) else {
                entry.retryAt = now.addingTimeInterval(Self.retryDelay)
                return
            }
            entry.preview = preview
            save(preview.content, for: entry.url)
        }
        entry.loading = task
        return task
    }

    func removeAll() {
        generation += 1
        entries.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
    }

    private func save(_ content: LinkPreview.Content, for url: URL) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(content) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: url), options: .atomic)
    }

    private func fileURL(for url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8))
        return directory.appendingPathComponent(hash.map { String(format: "%02x", $0) }.joined())
    }

    private static func removeOldFiles(in directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let oldest = Date().addingTimeInterval(-maxFileAge)
        for file in files {
            let saved = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let saved, saved < oldest { try? FileManager.default.removeItem(at: file) }
        }
    }
}

enum LinkPreviewFetcher {
    /// Sharp at the widest card on a 3x screen, without keeping huge pictures.
    static let maxPixelSize = 840

    /// nil when the page can't be loaded in time.
    @MainActor
    static func fetch(_ url: URL) async -> LinkPreview.Content? {
        let provider = LPMetadataProvider()
        provider.timeout = 15
        guard let metadata = try? await provider.startFetchingMetadata(for: url) else { return nil }
        var content = LinkPreview.Content(title: metadata.title, url: metadata.url ?? url)
        if let image = metadata.imageProvider {
            content.imageData = await scaledImage(from: image)
        }
        if content.imageData == nil, let icon = metadata.iconProvider {
            content.imageData = await scaledImage(from: icon)
            content.imageIsIcon = true
        }
        return content
    }

    @MainActor
    private static func scaledImage(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: .image) { data, _ in
                continuation.resume(returning: data.flatMap(scaled))
            }
        }
    }

    static func scaled(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let picture = UIImage(cgImage: image)
        return isOpaque ? picture.jpegData(compressionQuality: 0.8) : picture.pngData()
    }
}
