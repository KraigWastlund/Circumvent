import Foundation

/// Uploads a prepared photo or video with its thumbnail. Used by the app's outbox and the share
/// extension. `progress` reports the thumbnail and the main file, each 0...1.
extension MediaRepository {
    func upload(
        _ image: PreparedImage,
        objectId: String,
        chatId: String,
        senderId: String,
        progress: @escaping (_ thumbnail: Double, _ main: Double) -> Void
    ) async throws -> MediaMessageDraft {
        try MediaLimits.validate(byteCount: image.full.data.count, kind: .image)
        let thumbnailPath = MediaPaths.thumbnailPath(chatId: chatId, senderId: senderId, objectId: objectId)
        try await upload(data: image.thumbnail.data, to: thumbnailPath, contentType: "image/jpeg") { progress($0, 0) }
        let draft = MediaMessageDraft(
            chatId: chatId,
            senderId: senderId,
            objectId: objectId,
            kind: .image,
            width: Int(image.full.pixelSize.width),
            height: Int(image.full.pixelSize.height),
            durationSeconds: nil,
            sizeBytes: image.full.data.count,
            hasThumbnail: true,
            isGif: image.isGif
        )
        try await upload(data: image.full.data, to: draft.mediaPath, contentType: draft.contentType) { progress(1, $0) }
        return draft
    }

    func upload(
        _ video: PreparedVideo,
        objectId: String,
        chatId: String,
        senderId: String,
        progress: @escaping (_ thumbnail: Double, _ main: Double) -> Void
    ) async throws -> MediaMessageDraft {
        try MediaLimits.validate(byteCount: video.sizeBytes, kind: .video)
        if let poster = video.poster {
            let thumbnailPath = MediaPaths.thumbnailPath(chatId: chatId, senderId: senderId, objectId: objectId)
            try await upload(data: poster.data, to: thumbnailPath, contentType: "image/jpeg") { progress($0, 0) }
        }
        let draft = MediaMessageDraft(
            chatId: chatId,
            senderId: senderId,
            objectId: objectId,
            kind: .video,
            width: video.width,
            height: video.height,
            durationSeconds: video.durationSeconds,
            sizeBytes: video.sizeBytes,
            hasThumbnail: video.poster != nil
        )
        try await upload(fileURL: video.fileURL, to: draft.mediaPath, contentType: "video/mp4") { progress(1, $0) }
        return draft
    }
}
