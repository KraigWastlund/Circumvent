import Foundation

/// A photo, video or voice message the current user is sending that has not landed in Firestore yet.
/// Not `Identifiable`, so that a list has to say which id its rows go by: it must be `rowId`.
struct PendingMedia: Equatable {
    enum Phase: Equatable {
        case preparing
        case uploading(Double)
        case sending
        case failed(String)
    }

    /// Also the Firestore message ID and Storage object ID.
    let id: String
    let chatId: String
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
    /// False when retrying cannot help (e.g. the file is over the size cap).
    var canRetry = true

    /// Identity of the pending row in the thread, for both `ForEach` and `.id`. Must differ from
    /// the message's own row id: when both share one, SwiftUI keeps showing the pending row, with
    /// its "Sending…", after the message arrives.
    var rowId: String { "pending-\(id)" }

    var progress: Double {
        switch phase {
        case .preparing: return 0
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
