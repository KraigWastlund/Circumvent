import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Everything another app shared, sorted by how it is sent.
@MainActor
struct ShareItems {
    var media: [SharedMedia] = []
    /// Links and text, still to be loaded.
    private var words: [(provider: NSItemProvider, type: String, isLink: Bool)] = []
    /// Used when an app only fills in this and attaches nothing.
    private var contentText: String?
    /// Things that can't be sent, like a PDF.
    var unsupportedCount = 0

    init(_ items: [NSExtensionItem], folder: URL) {
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            guard let (kind, type) = ShareLogic.kind(ofTypes: provider.registeredTypeIdentifiers) else {
                unsupportedCount += 1
                continue
            }
            switch kind {
            case .media(let kind):
                media.append(SharedMedia(kind: kind, provider: provider, type: type, folder: folder))
            case .link:
                words.append((provider, type, true))
            case .text:
                words.append((provider, type, false))
            }
        }
        contentText = items.compactMap(\.attributedContentText?.string).first
    }

    /// The message to start with.
    func message() async -> String {
        var texts: [String] = []
        var links: [String] = []
        for word in words {
            guard let string = await word.provider.string(forType: word.type) else { continue }
            if word.isLink { links.append(string) } else { texts.append(string) }
        }
        if media.isEmpty, texts.isEmpty, links.isEmpty, let contentText { texts = [contentText] }
        return ShareLogic.message(texts: texts, links: links)
    }
}

/// One shared photo or video. Its file is copied right away, while the person picks a chat.
@MainActor
final class SharedMedia: Identifiable {
    enum Payload {
        case image(PreparedImage)
        case video(PreparedVideo)
    }

    let id = UUID()
    let kind: MediaKind
    /// Message ID, kept for a retry so its uploads overwrite the earlier ones.
    var messageId: String?
    private let copy: Task<URL, Error>
    private var payload: Payload?

    init(kind: MediaKind, provider: NSItemProvider, type: String, folder: URL) {
        self.kind = kind
        copy = Task { try await provider.copyFile(ofType: type, to: folder) }
    }

    func thumbnail(maxPixel: CGFloat) async -> UIImage? {
        guard let file = try? await copy.value else { return nil }
        let kind = kind
        return await Task.detached(priority: .utility) {
            if kind == .video {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
                return (try? await generator.image(at: .zero).image).map { UIImage(cgImage: $0) }
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }

    /// Shrinks the photo or video for sending, the same way the app does.
    func prepare() async throws -> Payload {
        if let payload { return payload }
        let file = try await copy.value
        let kind = kind
        let prepared: Payload = try await Task.detached(priority: .userInitiated) {
            if kind == .video {
                return .video(try await VideoProcessor.prepareUpload(from: file))
            }
            // Mapped, not read in: an extension gets little memory.
            return .image(try ImageProcessor.prepareUpload(from: Data(contentsOf: file, options: .mappedIfSafe)))
        }.value
        payload = prepared
        return prepared
    }

    func discard() {
        copy.cancel()
        if case .video(let video)? = payload { VideoProcessor.removeTemporaryFile(video.fileURL) }
        payload = nil
    }
}

private extension NSItemProvider {
    /// Text, or a link's address.
    func string(forType type: String) async -> String? {
        await withCheckedContinuation { continuation in
            loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                switch item {
                case let url as URL: continuation.resume(returning: url.absoluteString)
                case let string as String: continuation.resume(returning: string)
                case let string as NSAttributedString: continuation.resume(returning: string.string)
                case let data as Data: continuation.resume(returning: String(data: data, encoding: .utf8))
                default: continuation.resume(returning: nil)
                }
            }
        }
    }

    func copyFile(ofType type: String, to folder: URL) async throws -> URL {
        let ext = UTType(type)?.preferredFilenameExtension
        @Sendable func destination(_ ext: String?) -> URL {
            let url = folder.appendingPathComponent(UUID().uuidString)
            return ext.map { url.appendingPathExtension($0) } ?? url
        }
        let copied: URL? = await withCheckedContinuation { continuation in
            _ = loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                // The file is gone once this returns.
                guard let url else { return continuation.resume(returning: nil) }
                let copy = destination(url.pathExtension.isEmpty ? ext : url.pathExtension)
                let isCopied = (try? FileManager.default.copyItem(at: url, to: copy)) != nil
                continuation.resume(returning: isCopied ? copy : nil)
            }
        }
        if let copied { return copied }
        // Some apps, like the screenshot editor, hand over an image instead of a file.
        return try await withCheckedThrowingContinuation { continuation in
            loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                continuation.resume(with: Result {
                    let copy = destination(ext)
                    switch item {
                    case let url as URL: try FileManager.default.copyItem(at: url, to: copy)
                    case let data as Data: try data.write(to: copy)
                    case let image as UIImage:
                        guard let data = image.jpegData(compressionQuality: 0.95) else { throw MediaError.unreadable }
                        try data.write(to: copy)
                    default: throw MediaError.unreadable
                    }
                    return copy
                })
            }
        }
    }
}
