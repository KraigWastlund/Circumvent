import Foundation
import Observation
import PhotosUI
import SwiftUI

/// Drives photo/video/voice sends: load from the picker (or take a camera capture or recording) → compress → upload to Storage with
/// progress → write the Firestore message. Failures stay visible with Retry / Discard.
/// Lives for the app session (in memory), so leaving a thread does not cancel a send.
@MainActor
@Observable
final class MediaOutbox {
    private(set) var state = MediaOutboxState()

    private enum Payload {
        case image(PreparedImage)
        case video(PreparedVideo)
        case audio(VoiceRecording)
    }

    /// Where a photo or video comes from until it's prepared.
    private enum Source {
        case picker(PhotosPickerItem)
        case camera(CameraCapture)
        case pasted(Data)
    }

    private struct Job {
        let chatId: String
        let senderId: String
        /// The message this one replies to.
        let replyToId: String?
        /// nil for voice, which starts with its payload, and once a capture or pasted photo is prepared.
        var source: Source?
        var payload: Payload?
    }

    @ObservationIgnored private var jobs: [String: Job] = [:]
    @ObservationIgnored private let chats = ChatRepository()
    @ObservationIgnored private let media = MediaRepository()

    func items(for chatId: String, excluding messages: [Message]) -> [PendingMedia] {
        state.items(for: chatId, excluding: messages)
    }

    static func kind(of item: PhotosPickerItem) -> MediaKind {
        item.supportedContentTypes.contains { $0.conforms(to: .movie) } ? .video : .image
    }

    func send(_ item: PhotosPickerItem, chatId: String, senderId: String, replyToId: String? = nil) {
        let id = chats.newMessageId(chatId: chatId)
        guard MediaPaths.isValidObjectId(id) else { return }
        state.enqueue(PendingMedia(id: id, chatId: chatId, kind: Self.kind(of: item), createdAt: Date()))
        jobs[id] = Job(chatId: chatId, senderId: senderId, replyToId: replyToId, source: .picker(item), payload: nil)
        run(id)
    }

    /// Sends a photo or video just taken with the camera. The outbox owns a video's file and
    /// keeps it until it's prepared, so a failed attempt can be retried.
    func sendCapture(_ capture: CameraCapture, chatId: String, senderId: String, replyToId: String? = nil) {
        let id = chats.newMessageId(chatId: chatId)
        guard MediaPaths.isValidObjectId(id) else {
            capture.removeFile()
            return
        }
        state.enqueue(PendingMedia(id: id, chatId: chatId, kind: capture.kind, createdAt: Date()))
        jobs[id] = Job(chatId: chatId, senderId: senderId, replyToId: replyToId, source: .camera(capture), payload: nil)
        run(id)
    }

    /// Sends a photo pasted into the message box.
    func sendPasted(_ photo: Data, chatId: String, senderId: String, replyToId: String? = nil) {
        let id = chats.newMessageId(chatId: chatId)
        guard MediaPaths.isValidObjectId(id) else { return }
        state.enqueue(PendingMedia(id: id, chatId: chatId, kind: .image, createdAt: Date()))
        jobs[id] = Job(chatId: chatId, senderId: senderId, replyToId: replyToId, source: .pasted(photo), payload: nil)
        run(id)
    }

    /// Sends a finished voice recording. The outbox owns (and later removes or caches) its file.
    func sendVoice(_ recording: VoiceRecording, chatId: String, senderId: String, replyToId: String? = nil) {
        let id = chats.newMessageId(chatId: chatId)
        guard MediaPaths.isValidObjectId(id) else {
            try? FileManager.default.removeItem(at: recording.fileURL)
            return
        }
        state.enqueue(PendingMedia(id: id, chatId: chatId, kind: .audio, createdAt: Date()))
        jobs[id] = Job(chatId: chatId, senderId: senderId, replyToId: replyToId, source: nil, payload: .audio(recording))
        run(id)
    }

    func retry(_ id: String) {
        guard state.item(id: id)?.isFailed == true, jobs[id] != nil else { return }
        state.setPhase(jobs[id]?.payload == nil ? .preparing : .uploading(0), for: id)
        run(id)
    }

    func discard(_ id: String) {
        if case .camera(let capture)? = jobs[id]?.source { capture.removeFile() }
        if let payload = jobs[id]?.payload { Self.removeFile(of: payload) }
        jobs[id] = nil
        state.remove(id: id)
    }

    func discardAll() {
        for id in jobs.keys { discard(id) }
        for item in state.items { state.remove(id: item.id) }
    }

    /// Call with the thread's Firestore message IDs; removes pending bubbles that landed.
    func reconcile(chatId: String, messageIds: [String]) {
        let delivered = Set(messageIds)
        for item in state.items(for: chatId) where delivered.contains(item.id) {
            finish(item.id)
        }
        state.reconcile(chatId: chatId, deliveredIds: delivered)
    }

    private static func removeFile(of payload: Payload) {
        switch payload {
        case .image:
            break
        case .video(let video):
            VideoProcessor.removeTemporaryFile(video.fileURL)
        case .audio(let recording):
            try? FileManager.default.removeItem(at: recording.fileURL)
        }
    }

    // MARK: - Pipeline

    private func run(_ id: String) {
        Task { await process(id) }
    }

    private func process(_ id: String) async {
        guard let pending = state.item(id: id), var job = jobs[id] else { return }
        do {
            if job.payload == nil {
                let prepared = try await prepare(job: job, kind: pending.kind)
                guard jobs[id] != nil else {
                    // Discarded (e.g. signed out) while preparing: don't bring it back.
                    Self.removeFile(of: prepared)
                    return
                }
                job.payload = prepared
                if case .camera(let capture)? = job.source {
                    capture.removeFile()
                    job.source = nil
                }
                if case .pasted? = job.source { job.source = nil }
                jobs[id] = job
            }
            guard let payload = job.payload else { throw MediaError.unreadable }
            applyPreview(payload, to: id)
            guard jobs[id] != nil else { return }

            var draft = try await upload(payload, id: id, job: job)
            draft.replyToId = job.replyToId
            guard jobs[id] != nil else { return }
            state.setPhase(.sending, for: id)
            try await chats.sendMedia(draft)
            finish(id)
            state.remove(id: id)
        } catch {
            guard jobs[id] != nil else { return }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            state.update(id: id) { item in
                item.phase = .failed(message)
                if case .tooLarge? = error as? MediaError { item.canRetry = false }
                if case .empty? = error as? MediaError { item.canRetry = false }
            }
        }
    }

    private func prepare(job: Job, kind: MediaKind) async throws -> Payload {
        switch job.source {
        case .picker(let item)?:
            return try await prepare(item, kind: kind)
        case .camera(.photo(let image))?:
            return .image(try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.prepareUpload(from: image)
            }.value)
        case .camera(.video(let url))?:
            return .video(try await Task.detached(priority: .userInitiated) {
                try await VideoProcessor.prepareUpload(from: url)
            }.value)
        case .pasted(let data)?:
            return .image(try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.prepareUpload(from: data)
            }.value)
        case nil:
            throw MediaError.unreadable
        }
    }

    private func prepare(_ pickerItem: PhotosPickerItem, kind: MediaKind) async throws -> Payload {
        switch kind {
        case .audio:
            // Voice jobs are created with their payload; there is nothing to prepare.
            throw MediaError.unreadable
        case .image:
            guard let data = try await pickerItem.loadTransferable(type: Data.self) else {
                throw MediaError.unreadable
            }
            let prepared = try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.prepareUpload(from: data)
            }.value
            return .image(prepared)
        case .video:
            guard let movie = try await pickerItem.loadTransferable(type: PickedMovie.self) else {
                throw MediaError.unreadable
            }
            let sourceURL = movie.url
            defer { VideoProcessor.removeTemporaryFile(sourceURL) }
            let prepared = try await Task.detached(priority: .userInitiated) {
                try await VideoProcessor.prepareUpload(from: sourceURL)
            }.value
            return .video(prepared)
        }
    }

    private func applyPreview(_ payload: Payload, to id: String) {
        state.update(id: id) { item in
            switch payload {
            case .image(let image):
                item.previewJPEG = image.thumbnail.data
                item.width = Int(image.full.pixelSize.width)
                item.height = Int(image.full.pixelSize.height)
            case .video(let video):
                item.previewJPEG = video.poster?.data
                item.width = video.width
                item.height = video.height
            case .audio(let recording):
                item.durationSeconds = recording.durationSeconds
                item.waveform = recording.waveform
            }
        }
    }

    private func upload(_ payload: Payload, id: String, job: Job) async throws -> MediaMessageDraft {
        state.setPhase(.uploading(0), for: id)
        let report: (Double, Double) -> Void = { [weak self] thumb, main in
            guard let self, self.state.item(id: id)?.isFailed == false else { return }
            self.state.setPhase(.uploading(UploadProgress.combined(thumbnail: thumb, main: main)), for: id)
        }
        let thumbnailPath = MediaPaths.thumbnailPath(chatId: job.chatId, senderId: job.senderId, objectId: id)

        switch payload {
        case .image(let image):
            try MediaLimits.validate(byteCount: image.full.data.count, kind: .image)
            try await media.upload(data: image.thumbnail.data, to: thumbnailPath, contentType: "image/jpeg") { report($0, 0) }
            let draft = MediaMessageDraft(
                chatId: job.chatId,
                senderId: job.senderId,
                objectId: id,
                kind: .image,
                width: Int(image.full.pixelSize.width),
                height: Int(image.full.pixelSize.height),
                durationSeconds: nil,
                sizeBytes: image.full.data.count,
                hasThumbnail: true
            )
            try await media.upload(data: image.full.data, to: draft.mediaPath, contentType: "image/jpeg") { report(1, $0) }
            return draft

        case .video(let video):
            try MediaLimits.validate(byteCount: video.sizeBytes, kind: .video)
            if let poster = video.poster {
                try await media.upload(data: poster.data, to: thumbnailPath, contentType: "image/jpeg") { report($0, 0) }
            }
            let draft = MediaMessageDraft(
                chatId: job.chatId,
                senderId: job.senderId,
                objectId: id,
                kind: .video,
                width: video.width,
                height: video.height,
                durationSeconds: video.durationSeconds,
                sizeBytes: video.sizeBytes,
                hasThumbnail: video.poster != nil
            )
            try await media.upload(fileURL: video.fileURL, to: draft.mediaPath, contentType: "video/mp4") { report(1, $0) }
            return draft

        case .audio(let recording):
            try MediaLimits.validate(byteCount: recording.sizeBytes, kind: .audio)
            let draft = MediaMessageDraft(
                chatId: job.chatId,
                senderId: job.senderId,
                objectId: id,
                kind: .audio,
                width: nil,
                height: nil,
                durationSeconds: recording.durationSeconds,
                sizeBytes: recording.sizeBytes,
                hasThumbnail: false,
                waveform: recording.waveform
            )
            try await media.upload(
                fileURL: recording.fileURL,
                to: draft.mediaPath,
                contentType: VoiceLimits.contentType
            ) { report(1, $0) }
            return draft
        }
    }

    /// Seeds the image cache with our local JPEGs, keeps our voice recording as the
    /// local copy for playback, and cleans up temp files.
    private func finish(_ id: String) {
        guard let job = jobs[id] else { return }
        let thumbnailPath = MediaPaths.thumbnailPath(chatId: job.chatId, senderId: job.senderId, objectId: id)
        switch job.payload {
        case .image(let image)?:
            MediaImageCache.shared.insert(image.thumbnail.data, for: thumbnailPath)
        case .video(let video)?:
            if let poster = video.poster {
                MediaImageCache.shared.insert(poster.data, for: thumbnailPath)
            }
            VideoProcessor.removeTemporaryFile(video.fileURL)
        case .audio(let recording)?:
            VoiceAudioCache.adopt(recording.fileURL, chatId: job.chatId, messageId: id)
        case nil:
            break
        }
        jobs[id] = nil
    }
}
