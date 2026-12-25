import Foundation

/// The text that was in the message box when photos or videos were sent from it.
struct PendingText: Equatable {
    let text: RichText
    var effect: MessageEffect?
    /// uid -> name as written.
    var mentions: [String: String] = [:]
}

/// A photo, video or voice message the current user is sending that has not landed in Firestore yet,
/// or the text sent with photos.
/// Not `Identifiable`, so that a list has to say which id its rows go by: it must be `rowId`.
struct PendingMedia: Equatable {
    enum Phase: Equatable {
        /// Text whose photos or videos aren't all sent yet.
        case waiting
        case preparing
        case uploading(Double)
        case sending
        case failed(String)
    }

    /// Also the Firestore message ID and Storage object ID.
    let id: String
    let chatId: String
    /// For `text`, what it is sent with.
    let kind: MediaKind
    let createdAt: Date
    var phase: Phase = .preparing
    /// Small local JPEG shown in the pending bubble.
    var previewJPEG: Data?
    var width: Int?
    var height: Int?
    /// Voice messages: length and bars for the pending voice bubble.
    var durationSeconds: Double?
    var waveform: [Float]?
    /// Set when this is the text of photos or videos. It becomes a message of its own, below them.
    var text: PendingText?
    /// False when retrying cannot help (e.g. the file is over the size cap).
    var canRetry = true

    /// Identity of the pending row in the thread, for both `ForEach` and `.id`. Must differ from
    /// the message's own row id: when both share one, SwiftUI keeps showing the pending row, with
    /// its "Sending…", after the message arrives.
    var rowId: String { "pending-\(id)" }

    var progress: Double {
        switch phase {
        case .waiting, .preparing: return 0
        case .uploading(let value): return value
        case .sending: return 1
        case .failed: return 0
        }
    }

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    var failureMessage: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }
}

/// Pure state for in-flight media sends. Failed items stay until retried or discarded,
/// so a failed or offline send never silently disappears.
struct MediaOutboxState: Equatable {
    private(set) var items: [PendingMedia] = []
    /// Sent messages the server is known to have, maybe before the thread's listener says so.
    private(set) var deliveredIds: Set<String> = []

    /// What a text that was sent with photos or videos waits for.
    private struct Caption: Equatable {
        var mediaIds: Set<String>
        var hasSentMedia = false
    }

    /// By the id of the text's item.
    private var captions: [String: Caption] = [:]

    func items(for chatId: String) -> [PendingMedia] {
        items.filter { $0.chatId == chatId }.sorted { $0.createdAt < $1.createdAt }
    }

    /// Pending items to show below `messages`: never one whose message is already in the thread.
    func items(for chatId: String, excluding messages: [Message]) -> [PendingMedia] {
        let pending = items(for: chatId)
        guard !pending.isEmpty else { return [] }
        let landed = Set(messages.map(\.id))
        return pending.filter { !landed.contains($0.id) }
    }

    func item(id: String) -> PendingMedia? {
        items.first { $0.id == id }
    }

    mutating func enqueue(_ item: PendingMedia) {
        guard !items.contains(where: { $0.id == item.id }) else { return }
        items.append(item)
    }

    /// Adds the text sent with `mediaIds`, to go out once those are settled.
    mutating func enqueue(_ item: PendingMedia, after mediaIds: Set<String>) {
        enqueue(item)
        setPhase(.waiting, for: item.id)
        captions[item.id] = Caption(mediaIds: mediaIds)
    }

    /// Call when a photo or video was sent or given up. Returns the id of the text to send now,
    /// if this was the last one it waited for.
    mutating func settle(mediaId: String, wasSent: Bool) -> String? {
        guard let id = captions.first(where: { $0.value.mediaIds.contains(mediaId) })?.key,
              var caption = captions[id] else { return nil }
        caption.mediaIds.remove(mediaId)
        if wasSent { caption.hasSentMedia = true }
        guard caption.mediaIds.isEmpty else {
            captions[id] = caption
            return nil
        }
        captions[id] = nil
        if caption.hasSentMedia { return id }
        // On its own it may make no sense, so that is up to the user.
        update(id: id) {
            $0.phase = .failed("The \($0.kind.noun) wasn't sent. Retry sends only this text.")
        }
        return nil
    }

    mutating func removeAll() {
        items = []
        captions = [:]
    }

    mutating func update(id: String, _ change: (inout PendingMedia) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    mutating func setPhase(_ phase: PendingMedia.Phase, for id: String) {
        update(id: id) { $0.phase = phase }
    }

    mutating func remove(id: String) {
        items.removeAll { $0.id == id }
    }

    mutating func markDelivered(id: String) {
        deliveredIds.insert(id)
    }

    /// `messages` without "Sending…" on the ones the server is known to have. Firestore keeps
    /// reporting a message as unsent until its listener catches up, which can take long.
    func confirmingDelivered(_ messages: [Message]) -> [Message] {
        guard messages.contains(where: { $0.isSending && deliveredIds.contains($0.id) }) else { return messages }
        return messages.map { message in
            guard message.isSending, deliveredIds.contains(message.id) else { return message }
            var message = message
            message.isSending = false
            return message
        }
    }

    /// Drops pending items whose message has appeared in the chat's listener
    /// (including a "failed" item whose write actually landed), avoiding duplicates.
    mutating func reconcile(chatId: String, deliveredIds: Set<String>) {
        items.removeAll { item in
            item.chatId == chatId && deliveredIds.contains(item.id)
        }
    }
}
