import Foundation
import UIKit
import FirebaseStorage

/// Firebase Storage access for chat media (`chats/{chatId}/media/{uid}/…`).
final class MediaRepository {
    private var storage: Storage { Storage.storage() }

    func upload(data: Data, to path: String, contentType: String, progress: @escaping (Double) -> Void) async throws {
        let metadata = StorageMetadata()
        metadata.contentType = contentType
        let ref = storage.reference(withPath: path)
        try await observe(ref.putData(data, metadata: metadata), progress: progress)
    }

    func upload(fileURL: URL, to path: String, contentType: String, progress: @escaping (Double) -> Void) async throws {
        let metadata = StorageMetadata()
        metadata.contentType = contentType
        let ref = storage.reference(withPath: path)
        try await observe(ref.putFile(from: fileURL, metadata: metadata), progress: progress)
    }

    func downloadURL(path: String) async throws -> URL {
        try await storage.reference(withPath: path).downloadURL()
    }

    /// Best-effort delete; a missing object or offline failure is ignored.
    func deleteIfPresent(path: String) async {
        try? await storage.reference(withPath: path).delete()
    }

    func data(path: String, maxSize: Int = MediaLimits.imageMaxBytes) async throws -> Data {
        try await storage.reference(withPath: path).data(maxSize: Int64(maxSize))
    }

    private func observe(_ task: StorageUploadTask, progress: @escaping (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var finished = false
            task.observe(.progress) { snapshot in
                progress(snapshot.progress?.fractionCompleted ?? 0)
            }
            task.observe(.success) { _ in
                guard !finished else { return }
                finished = true
                task.removeAllObservers()
                continuation.resume()
            }
            task.observe(.failure) { snapshot in
                guard !finished else { return }
                finished = true
                task.removeAllObservers()
                continuation.resume(throwing: MediaError.uploadFailed(Self.message(for: snapshot.error)))
            }
        }
    }

    static func message(for error: Error?) -> String {
        guard let nsError = error as NSError?, nsError.domain == StorageErrorDomain else {
            return "Upload failed. Check your connection and try again."
        }
        switch StorageErrorCode(rawValue: nsError.code) {
        case .unauthorized, .unauthenticated:
            return "You don't have permission to send media in this chat."
        case .quotaExceeded:
            return "Storage is full right now. Try again later."
        case .retryLimitExceeded:
            return "Upload timed out. Check your connection and try again."
        case .cancelled:
            return "Upload cancelled."
        default:
            return "Upload failed. Check your connection and try again."
        }
    }
}

/// In-memory cache of downloaded thumbnails/photos keyed by Storage path.
@MainActor
final class MediaImageCache {
    static let shared = MediaImageCache()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    /// GIF files, which are played from their data.
    private let gifs = NSCache<NSString, NSData>()
    private var gifsInFlight: [String: Task<Data?, Never>] = [:]
    private let repository = MediaRepository()

    init() {
        cache.totalCostLimit = 64 * 1024 * 1024
        gifs.totalCostLimit = 60 * 1024 * 1024
    }

    func cachedImage(for path: String) -> UIImage? {
        cache.object(forKey: path as NSString)
    }

    func insert(_ data: Data, for path: String) {
        guard let image = UIImage(data: data) else { return }
        cache.setObject(image, forKey: path as NSString, cost: data.count)
    }

    func remove(_ path: String) {
        cache.removeObject(forKey: path as NSString)
        gifs.removeObject(forKey: path as NSString)
    }

    func insertGif(_ data: Data, for path: String) {
        gifs.setObject(data as NSData, forKey: path as NSString, cost: data.count)
    }

    func cachedGif(for path: String) -> Data? {
        gifs.object(forKey: path as NSString) as Data?
    }

    func gif(for path: String) async -> Data? {
        if let cached = cachedGif(for: path) { return cached }
        if let task = gifsInFlight[path] { return await task.value }
        let repository = self.repository
        let task = Task<Data?, Never> { try? await repository.data(path: path) }
        gifsInFlight[path] = task
        let data = await task.value
        gifsInFlight[path] = nil
        if let data { insertGif(data, for: path) }
        return data
    }

    func image(for path: String) async -> UIImage? {
        if let cached = cachedImage(for: path) { return cached }
        if let task = inFlight[path] { return await task.value }
        let repository = self.repository
        let task = Task<UIImage?, Never> {
            guard let data = try? await repository.data(path: path) else { return nil }
            return UIImage(data: data)
        }
        inFlight[path] = task
        let image = await task.value
        inFlight[path] = nil
        if let image {
            cache.setObject(image, forKey: path as NSString, cost: Int(image.size.width * image.size.height * 4))
        }
        return image
    }
}
