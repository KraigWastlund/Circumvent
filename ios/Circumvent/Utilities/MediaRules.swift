import Foundation
import CoreGraphics

/// Media kinds sent through the outbox. Mirrors the `image` / `video` / `audio` message types.
enum MediaKind: String, Sendable, Equatable {
    case image
    case video
    /// Voice message.
    case audio

    var messageType: MessageType {
        switch self {
        case .image: return .image
        case .video: return .video
        case .audio: return .audio
        }
    }

    var fileExtension: String {
        switch self {
        case .image: return "jpg"
        case .video: return "mp4"
        case .audio: return "m4a"
        }
    }

    /// Chat-list preview text, matching `MessageHelpers.previewText`.
    var previewText: String {
        switch self {
        case .image: return "Photo"
        case .video: return "Video"
        case .audio: return "Voice message"
        }
    }

    /// Lowercase noun for status lines ("Uploading voice message…").
    var noun: String {
        switch self {
        case .image: return "photo"
        case .video: return "video"
        case .audio: return "voice message"
        }
    }
}

enum MediaError: LocalizedError, Equatable {
    case tooLarge(MediaKind)
    case empty
    case unreadable
    case videoExportFailed
    case uploadFailed(String)

    var errorDescription: String? {
        switch self {
        case .tooLarge(.image):
            return "This photo is too large to send (max 15 MB)."
        case .tooLarge(.video):
            return "This video is too large to send (max 50 MB). Try a shorter clip."
        case .tooLarge(.audio):
            return "This voice message is too large to send (max 10 MB)."
        case .empty:
            return "That file is empty."
        case .unreadable:
            return "Couldn't read that photo or video."
        case .videoExportFailed:
            return "Couldn't prepare that video for sending."
        case .uploadFailed(let reason):
            return reason
        }
    }
}

/// Size caps enforced by `firebase/storage.rules` (strictly less than the cap).
enum MediaLimits {
    static let imageMaxBytes = 15 * 1024 * 1024
    static let videoMaxBytes = 50 * 1024 * 1024
    /// Photos and videos that can wait in the message box at a time.
    static let maxPicked = 10
    /// Longest edge of an uploaded photo.
    static let imageMaxPixel: CGFloat = 2048
    /// Longest edge of a thumbnail / video poster frame.
    static let thumbnailMaxPixel: CGFloat = 480

    static func maxBytes(for kind: MediaKind) -> Int {
        switch kind {
        case .image: return imageMaxBytes
        case .video: return videoMaxBytes
        case .audio: return VoiceLimits.maxBytes
        }
    }

    static func validate(byteCount: Int, kind: MediaKind) throws {
        guard byteCount > 0 else { throw MediaError.empty }
        guard byteCount < maxBytes(for: kind) else { throw MediaError.tooLarge(kind) }
    }
}

/// Storage layout: `chats/{chatId}/media/{senderId}/{objectId}.{jpg|gif|mp4|m4a}`.
/// The object ID is the Firestore message ID, so a message and its media share one key.
enum MediaPaths {
    static func objectPath(chatId: String, senderId: String, objectId: String, kind: MediaKind) -> String {
        "chats/\(chatId)/media/\(senderId)/\(objectId).\(kind.fileExtension)"
    }

    /// An animated GIF: an `image` message whose file is a GIF instead of a JPEG.
    static func gifPath(chatId: String, senderId: String, objectId: String) -> String {
        "chats/\(chatId)/media/\(senderId)/\(objectId).gif"
    }

    static let gifContentType = "image/gif"

    static func isGif(_ path: String) -> Bool { path.hasSuffix(".gif") }

    static func thumbnailPath(chatId: String, senderId: String, objectId: String) -> String {
        "chats/\(chatId)/media/\(senderId)/\(objectId)_thumb.jpg"
    }

    static func contentType(for kind: MediaKind) -> String {
        switch kind {
        case .image: return "image/jpeg"
        case .video: return "video/mp4"
        case .audio: return VoiceLimits.contentType
        }
    }

    /// Matches `[A-Za-z0-9_-]{1,128}` from the rules (thumbnails append `_thumb`).
    static func isValidObjectId(_ objectId: String) -> Bool {
        guard (1...128).contains(objectId.count) else { return false }
        return objectId.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII
                || scalar == "_" || scalar == "-"
        }
    }
}

enum ImageSizing {
    /// Fits `size` within `maxPixel` on its longest edge without upscaling.
    static func scaledSize(for size: CGSize, maxPixel: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let longest = max(size.width, size.height)
        guard longest > maxPixel else { return size }
        let scale = maxPixel / longest
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// Bubble frame for a media message; square placeholder when dimensions are unknown.
    static func bubbleSize(width: Int?, height: Int?, maxWidth: CGFloat = 240, maxHeight: CGFloat = 320) -> CGSize {
        guard let width, let height, width > 0, height > 0 else {
            return CGSize(width: maxWidth, height: maxWidth)
        }
        let w = CGFloat(width)
        let h = CGFloat(height)
        let scale = min(maxWidth / w, maxHeight / h)
        return CGSize(width: (w * scale).rounded(), height: (h * scale).rounded())
    }
}

enum MediaDuration {
    static func label(seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

enum UploadProgress {
    /// Thumbnail upload counts for 10%, the main object for 90%.
    static func combined(thumbnail: Double, main: Double) -> Double {
        let t = min(max(thumbnail, 0), 1)
        let m = min(max(main, 0), 1)
        return t * 0.1 + m * 0.9
    }
}

/// Everything needed to write an image/video/voice message once its objects are uploaded.
struct MediaMessageDraft: Equatable {
    var chatId: String
    var senderId: String
    var objectId: String
    var kind: MediaKind
    var width: Int?
    var height: Int?
    var durationSeconds: Double?
    var sizeBytes: Int
    var hasThumbnail: Bool
    /// Images only: the file is an animated GIF.
    var isGif = false
    /// Voice messages only: 0...1 bar heights, stored as a hex string.
    var waveform: [Float]? = nil
    /// The message this one replies to.
    var replyToId: String? = nil

    var mediaPath: String {
        isGif
            ? MediaPaths.gifPath(chatId: chatId, senderId: senderId, objectId: objectId)
            : MediaPaths.objectPath(chatId: chatId, senderId: senderId, objectId: objectId, kind: kind)
    }

    var contentType: String { isGif ? MediaPaths.gifContentType : MediaPaths.contentType(for: kind) }

    var thumbnailPath: String? {
        hasThumbnail ? MediaPaths.thumbnailPath(chatId: chatId, senderId: senderId, objectId: objectId) : nil
    }

    var chatPreview: String { kind.previewText }

    /// Message document fields, excluding `createdAt` (server timestamp added by the repository).
    func messageFields() -> [String: Any] {
        var fields: [String: Any] = [
            "senderId": senderId,
            "type": kind.messageType.rawValue,
            "mediaPath": mediaPath,
            "contentType": contentType,
            "sizeBytes": sizeBytes
        ]
        if let thumbnailPath { fields["thumbnailPath"] = thumbnailPath }
        if let width, (1...20000).contains(width) { fields["width"] = width }
        if let height, (1...20000).contains(height) { fields["height"] = height }
        if kind == .video || kind == .audio, let durationSeconds, durationSeconds.isFinite, durationSeconds >= 0 {
            fields["durationSeconds"] = min(durationSeconds, 3600)
        }
        if kind == .audio, let waveform, !waveform.isEmpty {
            fields["waveform"] = VoiceWaveform.encode(waveform)
        }
        if let replyToId { fields[MessageReply.field] = replyToId }
        return fields
    }
}
