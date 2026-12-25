import Foundation
import Observation
import PhotosUI
import SwiftUI

/// A photo or video picked from the library. It waits in the message box until Send is tapped.
struct StagedMedia: Identifiable {
    let id = UUID()
    let chatId: String
    let kind: MediaKind
    let item: PhotosPickerItem
    var thumbnail: UIImage?
    /// False once there is a thumbnail, or none could be made.
    var isLoading = true
    /// Our copy of a video, once it is loaded.
    var movieURL: URL?
}

/// Drives photo/video/voice sends: load from the picker (or take a camera capture or recording) → compress → upload to Storage with
/// progress → write the Firestore message. Failures stay visible with Retry / Discard.
/// Lives for the app session (in memory), so leaving a thread does not cancel a send.
@MainActor
@Observable
final class MediaOutbox {
    private(set) var state = MediaOutboxState()
    /// Picked, in order, but not sent yet. In memory only.
    private(set) var staged: [StagedMedia] = []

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
    /// Texts sent with photos that are being written now.
    @ObservationIgnored private var textsInFlight: Set<String> = []
    @ObservationIgnored private let chats = ChatRepository()
    @ObservationIgnored private let media = MediaRepository()
    @ObservationIgnored private lazy var deliveryWatch = DeliveryWatch { [chats] id, chatId in
        await chats.serverHasMessage(chatId: chatId, messageId: id)
    } onDelivered: { [weak self] id in
        self?.state.markDelivered(id: id)
    }

    func items(for chatId: String, excluding messages: [Message]) -> [PendingMedia] {
        state.items(for: chatId, excluding: messages)
    }

    /// Changes when the server is found to have a sent message; see `confirmingDelivered`.
    var deliveredIds: Set<String> { state.deliveredIds }

    func confirmingDelivered(_ messages: [Message]) -> [Message] {
        state.confirmingDelivered(messages)
    }

    /// Runs `send` for a message that doesn't go through the outbox (text, GIF or poll), with the
    /// id to give it, and notes that the server has it as soon as `send` returns.
    func confirmingDelivery(chatId: String, of send: (_ messageId: String) async throws -> Void) async throws {
        let id = chats.newMessageId(chatId: chatId)
        try await send(id)
        state.markDelivered(id: id)
    }

    /// Call with an open thread's messages: asks the server about those that show "Sending…",
    /// however they were sent.
    func watchDelivery(chatId: String, messages: [Message]) {
        deliveryWatch.update(chatId: chatId, sendingIds: Set(messages.filter(\.isSending).map(\.id)))
    }

    /// Call when the thread closes. Opening it again reads what the server has by then.
    func stopWatchingDelivery(chatId: String) {
        deliveryWatch.update(chatId: chatId, sendingIds: [])
    }

    static func kind(of item: PhotosPickerItem) -> MediaKind {
        item.supportedContentTypes.contains { $0.conforms(to: .movie) } ? .video : .image
    }

    // MARK: - Message box

    func staged(in chatId: String) -> [StagedMedia] {
        staged.filter { $0.chatId == chatId }
    }

    /// How many more photos and videos fit in the message box of a chat.
    func roomToStage(in chatId: String) -> Int {
        max(0, MediaLimits.maxPicked - staged(in: chatId).count)
    }

    /// Adds picked photos and videos to the message box of a chat, as many as fit.
    func stage(_ items: [PhotosPickerItem], chatId: String) {
        for item in items.prefix(roomToStage(in: chatId)) {
            let media = StagedMedia(chatId: chatId, kind: Self.kind(of: item), item: item)
            staged.append(media)
            Task { await loadThumbnail(of: media) }
        }
    }

    func unstage(_ id: UUID) {
        guard let index = staged.firstIndex(where: { $0.id == id }) else { return }
        if let url = staged.remove(at: index).movieURL { VideoProcessor.removeTemporaryFile(url) }
    }

    func unstageAll(chatId: String) {
        for item in staged(in: chatId) { unstage(item.id) }
    }

    /// Failures are left for sending to report.
    private func loadThumbnail(of media: StagedMedia) async {
        defer { updateStaged(media.id) { $0.isLoading = false } }
        switch media.kind {
        case .audio:
            break
        case .image:
            guard let data = try? await media.item.loadTransferable(type: Data.self) else { return }
            let thumbnail = await Task.detached(priority: .userInitiated) {
                ImageProcessor.pickedThumbnail(from: data)
            }.value
            updateStaged(media.id) { $0.thumbnail = thumbnail }
        case .video:
            guard let movie = try? await media.item.loadTransferable(type: PickedMovie.self) else { return }
            // Kept for sending, so that the video isn't loaded twice.
            guard updateStaged(media.id, { $0.movieURL = movie.url }) else {
                // Sent or taken out in the meantime.
                VideoProcessor.removeTemporaryFile(movie.url)
                return
            }
            let thumbnail = await VideoProcessor.pickedThumbnail(from: movie.url)
            updateStaged(media.id) { $0.thumbnail = thumbnail }
        }
    }

    @discardableResult
    private func updateStaged(_ id: UUID, _ change: (inout StagedMedia) -> Void) -> Bool {
        guard let index = staged.firstIndex(where: { $0.id == id }) else { return false }
        change(&staged[index])
        return true
    }

    /// Sends what is in the message box of a chat. The first photo or video is the reply. `text`
    /// follows as a message of its own once they are sent, so it shows below them.
    func sendStaged(chatId: String, senderId: String, text: PendingText? = nil, replyToId: String? = nil) {
        let picked = staged(in: chatId)
        guard let last = picked.last else { return }
        staged.removeAll { $0.chatId == chatId }
        let start = Date()
        var ids: [String] = []
        for (index, media) in picked.enumerated() {
            let id = chats.newMessageId(chatId: chatId)
            state.enqueue(PendingMedia(
                // Apart, so that they stay in this order.
                id: id, chatId: chatId, kind: media.kind, createdAt: start.addingTimeInterval(Double(index) / 1000)
            ))
            jobs[id] = Job(
                chatId: chatId, senderId: senderId, replyToId: index == 0 ? replyToId : nil,
                source: media.movieURL.map { .camera(.video($0)) } ?? .picker(media.item), payload: nil
            )
            ids.append(id)
        }
        if let text {
            let id = chats.newMessageId(chatId: chatId)
            var item = PendingMedia(
                id: id, chatId: chatId, kind: last.kind,
                createdAt: start.addingTimeInterval(Double(picked.count) / 1000)
            )
            item.text = text
            state.enqueue(item, after: Set(ids))
            jobs[id] = Job(chatId: chatId, senderId: senderId, replyToId: nil, source: nil, payload: nil)
        }
        ids.forEach(run)
    }

    /// Notes that a photo or video is sent or given up, and sends the text that waited for it.
    private func settle(_ id: String, wasSent: Bool) {
        if let textId = state.settle(mediaId: id, wasSent: wasSent) { sendText(textId) }
    }

    private func sendText(_ id: String) {
        guard var item = state.item(id: id), let text = item.text, let job = jobs[id] else { return }
        state.setPhase(.sending, for: id)
        textsInFlight.insert(id)
        Task {
            do {
                try await chats.sendText(
                    chatId: job.chatId, senderId: job.senderId, text: text.text, effect: text.effect,
                    mentions: text.mentions, messageId: id
                )
                textsInFlight.remove(id)
                jobs[id] = nil
                state.markDelivered(id: id)
                state.remove(id: id)
            } catch {
                // Not in flight any more: signed out.
                guard textsInFlight.remove(id) != nil else { return }
                // The thread may have shown it for a moment, which took it out of here.
                item.phase = .failed(ChatAccess.sendErrorText(error, what: "that message"))
                jobs[id] = job
                state.remove(id: id)
                state.enqueue(item)
            }
        }
    }

    // MARK: - Sending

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
        guard let item = state.item(id: id), item.isFailed, jobs[id] != nil else { return }
        if item.text != nil {
            sendText(id)
            return
        }
        state.setPhase(jobs[id]?.payload == nil ? .preparing : .uploading(0), for: id)
        run(id)
    }

    func discard(_ id: String) {
        if case .camera(let capture)? = jobs[id]?.source { capture.removeFile() }
        if let payload = jobs[id]?.payload { Self.removeFile(of: payload) }
        jobs[id] = nil
        state.remove(id: id)
        settle(id, wasSent: false)
    }

    func discardAll() {
        // First, so that no text goes out because its photos are gone.
        state.removeAll()
        textsInFlight = []
        for id in Array(jobs.keys) { discard(id) }
        for item in staged { unstage(item.id) }
    }

    /// Call with the thread's Firestore message IDs; removes pending bubbles that landed.
    func reconcile(chatId: String, messageIds: [String]) {
        let delivered = Set(messageIds)
        for item in state.items(for: chatId) where delivered.contains(item.id) {
            finish(item.id)
            // It was sent after all. One that is still being sent is settled when that is done.
            if item.isFailed { settle(item.id, wasSent: true) }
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
                    // A quick video is uploaded as it is, so its file now belongs to the payload.
                    if case .quickVideo = capture {} else { capture.removeFile() }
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
            guard jobs[id] != nil else {
                // Discarded, which settled it, or an earlier try got through after all.
                settle(id, wasSent: true)
                return
            }
            state.setPhase(.sending, for: id)
            try await chats.sendMedia(draft)
            state.markDelivered(id: id)
            finish(id)
            state.remove(id: id)
            settle(id, wasSent: true)
        } catch {
            guard jobs[id] != nil else {
                // Already gone from the thread, so it can't be retried: its text mustn't wait for it.
                settle(id, wasSent: false)
                return
            }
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
        case .camera(.quickVideo(let url))?:
            return .video(try await Task.detached(priority: .userInitiated) {
                try await VideoProcessor.prepareRecorded(at: url)
            }.value)
        case .pasted(let data)?:
            return .image(try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.preparePasted(from: data)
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

        switch payload {
        case .image(let image):
            return try await media.upload(image, objectId: id, chatId: job.chatId, senderId: job.senderId, progress: report)

        case .video(let video):
            return try await media.upload(video, objectId: id, chatId: job.chatId, senderId: job.senderId, progress: report)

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

    /// Seeds the image cache with our local pictures, keeps our voice recording as the
    /// local copy for playback, and cleans up temp files.
    private func finish(_ id: String) {
        guard let job = jobs[id] else { return }
        let thumbnailPath = MediaPaths.thumbnailPath(chatId: job.chatId, senderId: job.senderId, objectId: id)
        switch job.payload {
        case .image(let image)?:
            MediaImageCache.shared.insert(image.thumbnail.data, for: thumbnailPath)
            if image.isGif {
                let path = MediaPaths.gifPath(chatId: job.chatId, senderId: job.senderId, objectId: id)
                MediaImageCache.shared.insertGif(image.full.data, for: path)
            }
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

/// Asks the server about messages that show "Sending…". It can have a message, and the other
/// person too, well before this device hears that its write went through: Firestore holds that
/// back until its listener catches up, which may not happen while the thread is open.
@MainActor
final class DeliveryWatch {
    /// Seconds before each question. The last one repeats, for a message that waits for a connection.
    nonisolated static let delays: [TimeInterval] = [2, 3, 5, 10, 20, 40]

    private let delays: [TimeInterval]
    private let serverHas: (_ id: String, _ chatId: String) async -> Bool
    private let onDelivered: (_ id: String) -> Void
    /// By chat, then message.
    private var checks: [String: [String: Task<Void, Never>]] = [:]

    init(
        delays: [TimeInterval] = DeliveryWatch.delays,
        serverHas: @escaping (_ id: String, _ chatId: String) async -> Bool,
        onDelivered: @escaping (_ id: String) -> Void
    ) {
        self.delays = delays
        self.serverHas = serverHas
        self.onDelivered = onDelivered
    }

    /// `sendingIds` are all the messages of the chat to ask about; others are let go.
    func update(chatId: String, sendingIds: Set<String>) {
        var current = checks[chatId] ?? [:]
        for (id, check) in current where !sendingIds.contains(id) {
            check.cancel()
            current[id] = nil
        }
        for id in sendingIds where current[id] == nil {
            current[id] = Task { [weak self, delays] in
                var attempt = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(delays[min(attempt, delays.count - 1)]))
                    attempt += 1
                    guard !Task.isCancelled, let self else { return }
                    let isDelivered = await self.serverHas(id, chatId)
                    guard !Task.isCancelled else { return }
                    if isDelivered {
                        self.onDelivered(id)
                        return
                    }
                }
            }
        }
        checks[chatId] = current.isEmpty ? nil : current
    }
}
