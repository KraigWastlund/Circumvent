import UIKit

/// Chat background images, kept in memory and in the Caches folder so a thread opens with
/// its background right away and offline. An image's path never changes contents, so
/// entries can't go stale; a chat keeps only its latest file.
@MainActor
final class ChatBackgroundStore {
    static let shared = ChatBackgroundStore()

    private let memory = NSCache<NSString, UIImage>()
    private let directory: URL
    private let download: (String) async throws -> Data

    init(
        directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChatBackgrounds", isDirectory: true),
        download: @escaping (String) async throws -> Data = { try await MediaRepository().data(path: $0) }
    ) {
        self.directory = directory
        self.download = download
        memory.countLimit = 3
    }

    func cachedImage(for path: String) -> UIImage? {
        memory.object(forKey: path as NSString)
    }

    /// nil when the image isn't on this device and can't be downloaded right now.
    func image(for path: String, chatId: String) async -> UIImage? {
        if let cached = cachedImage(for: path) { return cached }
        let file = fileURL(for: path)
        if let data = await Task.detached(operation: { try? Data(contentsOf: file) }).value,
           let image = await Self.decode(data) {
            memory.setObject(image, forKey: path as NSString)
            return image
        }
        guard let data = try? await download(path) else { return nil }
        return await store(data, path: path, chatId: chatId)
    }

    /// Saves an image and drops the chat's earlier ones.
    @discardableResult
    func store(_ data: Data, path: String, chatId: String) async -> UIImage? {
        guard let image = await Self.decode(data) else { return nil }
        memory.setObject(image, forKey: path as NSString)
        removeFiles(chatId: chatId)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: path), options: .atomic)
        return image
    }

    func removeFiles(chatId: String) {
        let prefix = Self.fileName(for: "chats/\(chatId)/background/")
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func fileURL(for path: String) -> URL {
        directory.appendingPathComponent(Self.fileName(for: path))
    }

    private static func fileName(for path: String) -> String {
        path.replacingOccurrences(of: "/", with: "_")
    }

    /// Decoded off the main thread, ready to draw.
    private static func decode(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            UIImage(data: data)?.preparingForDisplay()
        }.value
    }
}
