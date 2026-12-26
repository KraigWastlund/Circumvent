import FirebaseFirestore
import Foundation

/// The chat open on the watch. Listens to its newest messages while the watch keeps asking for it,
/// so that changes get there right away, and stops soon after the watch stops asking.
@MainActor
final class WatchThreadFeed {
    let chatId: String
    let uid: String
    private(set) var messages: [Message] = []
    private(set) var isLoaded = false
    private(set) var lastAsked = Date()

    private let onChange: (WatchThreadFeed) -> Void
    private var listener: ListenerRegistration?
    private let readMarker = ReadMarker()

    /// Longer than the time between two questions in `WatchStore.follow`.
    static let keepAlive: TimeInterval = 40
    private static let loadTimeout: TimeInterval = 6

    init(chatId: String, uid: String, onChange: @escaping (WatchThreadFeed) -> Void) {
        self.chatId = chatId
        self.uid = uid
        self.onChange = onChange
        listener = ChatRepository().listenToMessages(
            chatId: chatId, range: .newest(limit: WatchLink.maxMessages)
        ) { [weak self] page in
            // Firestore calls back on the main queue.
            MainActor.assumeIsolated { self?.receive(page) }
        }
    }

    private func receive(_ page: MessagePageSnapshot) {
        messages = page.messages
        if !page.isFromCache { isLoaded = true }
        if isLoaded { onChange(self) }
    }

    func asked() { lastAsked = Date() }

    var isWatched: Bool { listener != nil && Date().timeIntervalSince(lastAsked) < Self.keepAlive }

    /// Waits for the server's messages. Offline, the ones on this iPhone have to do.
    func load() async {
        let deadline = Date().addingTimeInterval(Self.loadTimeout)
        while !isLoaded, listener != nil, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Marks the chat read when there is something new to read. Returns whether it did.
    func markRead(_ chat: Chat) async -> Bool {
        guard isWatched, let mark = readMarker.next(chat: chat, messages: messages, currentUid: uid) else {
            return false
        }
        do {
            try await ChatRepository().markRead(chatId: chatId, uid: uid)
            return true
        } catch {
            readMarker.failed(mark)
            return false
        }
    }

    func stop() {
        listener?.remove()
        listener = nil
    }
}
