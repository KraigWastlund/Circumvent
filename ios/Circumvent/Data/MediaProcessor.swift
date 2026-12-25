import Foundation
import AVFoundation
import CoreGraphics
import CoreTransferable
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct ProcessedImage: Equatable, Sendable {
    var data: Data
    var pixelSize: CGSize
}

struct PreparedImage: Equatable, Sendable {
    var full: ProcessedImage
    var thumbnail: ProcessedImage
    /// `full` is an animated GIF instead of a JPEG. The thumbnail is always a JPEG.
    var isGif = false
}

struct PreparedVideo: Equatable, Sendable {
    var fileURL: URL
    var sizeBytes: Int
    var width: Int?
    var height: Int?
    var durationSeconds: Double
    var poster: ProcessedImage?
}

/// Decodes any ImageIO-readable photo (HEIC, JPEG, PNG, …), applies EXIF orientation,
/// downscales, and re-encodes as a metadata-free JPEG (no GPS/EXIF leaves the device).
enum ImageProcessor {
    static let qualitySteps: [CGFloat] = [0.8, 0.65, 0.5, 0.35]

    static func prepareUpload(from data: Data) throws -> PreparedImage {
        guard !data.isEmpty else { throw MediaError.empty }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw MediaError.unreadable
        }
        let full = try jpeg(from: source, maxPixel: MediaLimits.imageMaxPixel, kind: .image)
        let thumbnail = try jpeg(from: source, maxPixel: MediaLimits.thumbnailMaxPixel, kind: .image)
        return PreparedImage(full: full, thumbnail: thumbnail)
    }

    /// A small picture of a picked photo, for the message box. Nil when it can't be read;
    /// sending it says what is wrong.
    static func pickedThumbnail(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: MediaLimits.thumbnailMaxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// A pasted photo. An animated GIF, as GIF keyboards put on the pasteboard, is sent as it
    /// is so it keeps playing. One over the photo limits goes out as a still photo.
    static func preparePasted(from data: Data) throws -> PreparedImage {
        var prepared = try prepareUpload(from: data)
        if let size = animatedGifSize(data), max(size.width, size.height) <= MediaLimits.imageMaxPixel,
           data.count < MediaLimits.imageMaxBytes {
            prepared.full = ProcessedImage(data: data, pixelSize: size)
            prepared.isGif = true
        }
        return prepared
    }

    /// Pixel size of a GIF with more than one frame; nil for anything else.
    private static func animatedGifSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.gif.identifier,
              CGImageSourceGetCount(source) > 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, width > 0,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, height > 0
        else { return nil }
        return CGSize(width: width, height: height)
    }

    /// A camera shot. The JPEG step keeps the capture orientation in EXIF for the decode to apply.
    static func prepareUpload(from image: UIImage) throws -> PreparedImage {
        guard let data = image.jpegData(compressionQuality: 0.95) else { throw MediaError.unreadable }
        return try prepareUpload(from: data)
    }

    /// Profile photo: orientation-corrected, center-cropped square of at most
    /// `maxPixel` per side, metadata-free JPEG kept under `maxBytes`.
    static func prepareAvatar(
        from data: Data,
        maxPixel: CGFloat = 512,
        maxBytes: Int = 1_500_000
    ) throws -> ProcessedImage {
        guard !data.isEmpty else { throw MediaError.empty }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw MediaError.unreadable
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let pixelHeight = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let longest = max(pixelWidth, pixelHeight)
        let shortest = min(pixelWidth, pixelHeight)
        // Scale so the short side lands at maxPixel (never upscale), then crop.
        var target = longest > 0 ? CGFloat(longest) : maxPixel * 4
        if shortest > 0, CGFloat(shortest) > maxPixel {
            target = (CGFloat(longest) * maxPixel / CGFloat(shortest)).rounded(.up)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: target
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw MediaError.unreadable
        }
        let side = min(decoded.width, decoded.height, Int(maxPixel))
        guard side > 0 else { throw MediaError.unreadable }
        let cropRect = CGRect(
            x: (decoded.width - side) / 2,
            y: (decoded.height - side) / 2,
            width: side,
            height: side
        )
        guard let square = decoded.cropping(to: cropRect) else { throw MediaError.unreadable }

        for quality in qualitySteps {
            guard let jpeg = encodeJPEG(square, quality: quality) else { throw MediaError.unreadable }
            if jpeg.count < maxBytes {
                return ProcessedImage(data: jpeg, pixelSize: CGSize(width: side, height: side))
            }
        }
        throw MediaError.uploadFailed("That photo couldn't be compressed enough to upload.")
    }

    /// Decodes a photo for the profile-photo crop screen: EXIF orientation applied
    /// (so rotated camera shots are upright) and downscaled so the short side is at
    /// most `maxShortSide` and the long side at most `maxLongSide`, which keeps
    /// memory bounded while leaving enough pixels for a zoomed-in 512 px avatar.
    static func decodeForCropping(
        from data: Data,
        maxShortSide: CGFloat = 2048,
        maxLongSide: CGFloat = 4096
    ) throws -> CGImage {
        guard !data.isEmpty else { throw MediaError.empty }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw MediaError.unreadable
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = CGFloat((properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0)
        let pixelHeight = CGFloat((properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0)
        let longest = max(pixelWidth, pixelHeight)
        let shortest = min(pixelWidth, pixelHeight)
        var target = longest > 0 ? min(longest, maxLongSide) : maxLongSide
        if shortest > maxShortSide {
            target = min(target, (longest * maxShortSide / shortest).rounded(.up))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: target
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw MediaError.unreadable
        }
        return image
    }

    /// Profile photo from a user-chosen square crop of an already oriented image
    /// (see `decodeForCropping`). The crop is re-encoded at high quality and then
    /// run through `prepareAvatar`, so the final size, quality steps and byte
    /// limit are exactly the same as for any other avatar.
    static func prepareAvatar(
        from image: CGImage,
        cropRect: CGRect,
        maxPixel: CGFloat = 512,
        maxBytes: Int = 1_500_000
    ) throws -> ProcessedImage {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = cropRect.integral.intersection(bounds)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1,
              let square = image.cropping(to: rect),
              let intermediate = encodeJPEG(square, quality: 0.95) else {
            throw MediaError.unreadable
        }
        return try prepareAvatar(from: intermediate, maxPixel: maxPixel, maxBytes: maxBytes)
    }

    /// JPEG from an already-decoded frame (used for video poster frames).
    static func jpeg(from image: CGImage, quality: CGFloat = 0.75) throws -> ProcessedImage {
        guard let data = encodeJPEG(image, quality: quality) else { throw MediaError.unreadable }
        return ProcessedImage(data: data, pixelSize: CGSize(width: image.width, height: image.height))
    }

    private static func jpeg(from source: CGImageSource, maxPixel: CGFloat, kind: MediaKind) throws -> ProcessedImage {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let pixelHeight = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let longest = max(pixelWidth, pixelHeight)
        let target = longest > 0 ? min(maxPixel, CGFloat(longest)) : maxPixel

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: target
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw MediaError.unreadable
        }

        for quality in qualitySteps {
            guard let data = encodeJPEG(image, quality: quality) else { throw MediaError.unreadable }
            if data.count < MediaLimits.maxBytes(for: kind) {
                return ProcessedImage(data: data, pixelSize: CGSize(width: image.width, height: image.height))
            }
        }
        throw MediaError.tooLarge(kind)
    }

    private static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil
        ) else {
            return nil
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// Basic video: re-export to H.264 MP4 at up to 720p, enforce the 50 MB cap,
/// and grab a poster frame for the bubble.
enum VideoProcessor {
    static let presets = [AVAssetExportPreset1280x720, AVAssetExportPreset960x540]

    static func prepareUpload(from sourceURL: URL) async throws -> PreparedVideo {
        let source = AVURLAsset(url: sourceURL)
        guard try await source.load(.isExportable) else { throw MediaError.videoExportFailed }

        var lastError: Error = MediaError.videoExportFailed
        for preset in presets {
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("circumvent-\(UUID().uuidString).mp4")
            do {
                try await export(source, preset: preset, to: output)
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: output)
                continue
            }
            let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            do {
                try MediaLimits.validate(byteCount: size, kind: .video)
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: output)
                continue
            }
            return try await describe(exported: output, sizeBytes: size)
        }
        throw lastError
    }

    /// The first frame of a picked video, for the message box.
    static func pickedThumbnail(from url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: MediaLimits.thumbnailMaxPixel, height: MediaLimits.thumbnailMaxPixel)
        return (try? await generator.image(at: .zero).image).map { UIImage(cgImage: $0) }
    }

    /// A quick video message, which `VideoMessageWriter` already made small: the file is sent
    /// as it is, without compressing it again.
    static func prepareRecorded(at url: URL) async throws -> PreparedVideo {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        try MediaLimits.validate(byteCount: size, kind: .video)
        return try await describe(exported: url, sizeBytes: size)
    }

    static func removeTemporaryFile(_ url: URL) {
        guard url.path.hasPrefix(FileManager.default.temporaryDirectory.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func export(_ asset: AVURLAsset, preset: String, to output: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw MediaError.videoExportFailed
        }
        session.shouldOptimizeForNetworkUse = true
        if #available(iOS 18.0, *) {
            try await session.export(to: output, as: .mp4)
        } else {
            session.outputURL = output
            session.outputFileType = .mp4
            let box = ExportSessionBox(session)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                box.session.exportAsynchronously {
                    continuation.resume()
                }
            }
            guard box.session.status == .completed else {
                throw box.session.error ?? MediaError.videoExportFailed
            }
        }
    }

    private static func describe(exported url: URL, sizeBytes: Int) async throws -> PreparedVideo {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        var width: Int?
        var height: Int?
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            width = Int(abs(rect.width).rounded())
            height = Int(abs(rect.height).rounded())
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: MediaLimits.thumbnailMaxPixel, height: MediaLimits.thumbnailMaxPixel)
        let posterTime = CMTime(seconds: min(0.5, max(duration / 2, 0)), preferredTimescale: 600)
        let poster = try? await ImageProcessor.jpeg(from: generator.image(at: posterTime).image)

        return PreparedVideo(
            fileURL: url,
            sizeBytes: sizeBytes,
            width: width,
            height: height,
            durationSeconds: duration.isFinite ? duration : 0,
            poster: poster
        )
    }
}

/// Lets the pre-iOS 18 completion handler reference the session without a Sendable warning.
private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) { self.session = session }
}

/// A movie picked from the photo library, copied into our temporary directory.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("circumvent-pick-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}
