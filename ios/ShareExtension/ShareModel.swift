import Foundation
import Observation

@MainActor
@Observable
final class ShareModel {
    enum Outcome {
        case sent, cancelled
    }

    enum Phase: Equatable {
        case loading
        case signedOut
        case loadFailed
        case choosing
        /// Progress is nil while a photo or video is being prepared or a message is on its way.
        case sending(label: String, progress: Double?)
        case sendFailed(String)
        /// Done, but some things couldn't be sent.
        case finished(problem: String)
    }

    private(set) var phase: Phase = .loading {
        didSet { onBusyChange(isSending) }
    }
    private(set) var chats: [Chat] = []
    private(set) var profiles: [String: PublicProfile] = [:]
    private(set) var media: [SharedMedia]
    var text = ""
    var selectedChatId: String?

    @ObservationIgnored private let items: ShareItems
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let backend = ShareBackend()
    @ObservationIgnored private let onFinish: (Outcome) -> Void
    @ObservationIgnored private let onBusyChange: (Bool) -> Void
    @ObservationIgnored private var uid: String?
    @ObservationIgnored private var loadedMessage = false
    @ObservationIgnored private var task: Task<Void, Never>?
    /// What a retry doesn't send again.
    private var sentIds: Set<UUID> = []
    @ObservationIgnored private var skipped: [UUID: String] = [:]

    init(
        items: [NSExtensionItem],
        onFinish: @escaping (Outcome) -> Void,
        onBusyChange: @escaping (Bool) -> Void
    ) {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.items = ShareItems(items, folder: folder)
        media = self.items.media
        self.onFinish = onFinish
        self.onBusyChange = onBusyChange
    }

    var currentUid: String { uid ?? "" }
    var unsupportedCount: Int { items.unsupportedCount }

    var isSending: Bool {
        if case .sending = phase { return true }
        return false
    }

    var hasSentMedia: Bool { !sentIds.isEmpty }

    /// Once part of it is in a chat, the rest goes there too.
    var canChangeChat: Bool { !isSending && !hasSentMedia }

    var canSend: Bool {
        switch phase {
        case .choosing, .sendFailed: break
        default: return false
        }
        return selectedChatId != nil && (!media.isEmpty || !trimmedText.isEmpty) && textProblem == nil
    }

    var textProblem: String? { ShareLogic.limitText(for: text) }

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func title(of chat: Chat) -> String {
        ChatIdentity.displayTitle(for: chat, currentUid: currentUid, profiles: profiles)
    }

    func start() {
        phase = .loading
        task = Task {
            if !loadedMessage {
                text = await items.message()
                loadedMessage = true
            }
            guard let uid = backend.connect() else {
                phase = .signedOut
                return
            }
            self.uid = uid
            do {
                (chats, profiles) = try await backend.loadChats(uid: uid)
                if chats.count == 1 { selectedChatId = chats[0].id }
                phase = .choosing
            } catch {
                phase = .loadFailed
            }
        }
    }

    func send() {
        guard canSend, let chatId = selectedChatId, let uid else { return }
        phase = .sending(label: "Sending…", progress: nil)
        task = Task {
            let activity = BackgroundActivity()
            await send(to: chatId, uid: uid)
            activity.end()
        }
    }

    func cancel() {
        task?.cancel()
        backend.cancelPendingWrite()
        finish(.cancelled)
    }

    /// Closes the message about what couldn't be sent.
    func done() {
        finish(hasSentMedia ? .sent : .cancelled)
    }

    private func finish(_ outcome: Outcome) {
        media.forEach { $0.discard() }
        try? FileManager.default.removeItem(at: folder)
        onFinish(outcome)
    }

    private func send(to chatId: String, uid: String) async {
        let kinds = media.map(\.kind)
        do {
            for (index, item) in media.enumerated() where !sentIds.contains(item.id) && skipped[item.id] == nil {
                let label = ShareLogic.progressLabel(kinds: kinds, index: index)
                phase = .sending(label: label, progress: nil)
                let payload: SharedMedia.Payload
                do {
                    payload = try await item.prepare()
                } catch {
                    try Task.checkCancellation()
                    // Trying again won't help this one; go on with the others.
                    skipped[item.id] = (error as? MediaError)?.errorDescription
                        ?? MediaError.unreadable.errorDescription
                    continue
                }
                try Task.checkCancellation()
                let messageId = item.messageId ?? backend.newMessageId(chatId: chatId)
                item.messageId = messageId
                let draft = try await backend.upload(payload, messageId: messageId, chatId: chatId, uid: uid) { [weak self] in
                    guard let self, self.isSending else { return }
                    self.phase = .sending(label: label, progress: $0)
                }
                try Task.checkCancellation()
                phase = .sending(label: label, progress: nil)
                try await backend.send(draft)
                sentIds.insert(item.id)
                item.discard()
            }
            // A caption alone makes no sense when none of its photos could be sent.
            if !trimmedText.isEmpty, media.isEmpty || hasSentMedia {
                try Task.checkCancellation()
                phase = .sending(label: "Sending message…", progress: nil)
                try await backend.send(text: trimmedText, chatId: chatId, uid: uid)
            }
        } catch {
            guard !Task.isCancelled else { return }
            phase = .sendFailed(error.localizedDescription)
            return
        }
        guard !Task.isCancelled else { return }
        if skipped.isEmpty {
            finish(.sent)
        } else {
            phase = .finished(problem: ShareLogic.skippedText(reasons: Array(skipped.values), total: media.count))
        }
    }
}

/// Asks iOS for time to finish a send when the person leaves the app they shared from.
private final class BackgroundActivity: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)

    init() {
        let done = done
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Sending to a Yak Yak chat") { isExpired in
            // iOS allows the time for as long as this doesn't return.
            if isExpired { done.signal() } else { done.wait() }
        }
    }

    func end() { done.signal() }
}
