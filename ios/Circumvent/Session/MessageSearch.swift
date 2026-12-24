import Foundation
import Observation

/// Where search gets messages from; `ChatRepository`, or a fake in tests.
protocol MessageSearchSource {
    /// All messages of a chat from the server, newest first, a page at a time.
    func searchPage(chatId: String) async throws -> MessageSearchPage
    /// Messages of a chat that are on this device.
    func messagesOnDevice(chatId: String) async -> [Message]
    /// Listens to messages created, edited or deleted from `date` on. Calls back on the main
    /// thread. Returns how to stop.
    func listenToChanges(
        chatId: String,
        change: MessageChange,
        from date: Date,
        onChange: @escaping (Result<MessageChangeSnapshot, Error>) -> Void
    ) -> () -> Void
}

enum MessageSearchError: Error {
    /// The user can't read this chat.
    case notAllowed
    /// The key to this chat's messages couldn't be loaded.
    case notReadable
}

struct MessageSearchPage {
    var messages: [Message]
    /// Gets the page after this one; nil on the last page.
    var next: (() async throws -> MessageSearchPage)?
}

struct MessageChangeSnapshot {
    var messages: [Message]
    /// Messages in `messages` that the server hasn't accepted yet.
    var pendingIds: Set<String> = []
    /// The server hasn't confirmed this; it can miss changes.
    var isFromCache: Bool
}

/// Finds words in the user's chats.
///
/// Firestore can't search text, so this happens on the device. The first search reads every
/// message of every chat once and keeps the words in a file per chat. Later searches only ask
/// for messages that were created, edited or deleted since, and listen for more while the
/// search is open. That costs a few document reads per chat instead of one per message.
///
/// A chat's saved messages are not searched until the server said what was deleted since, so
/// a deleted message can't show up. Without a connection they are, after a few seconds, and
/// `isIncomplete` is set.
@MainActor
@Observable
final class MessageSearch {
    private enum ChatState {
        /// Finding out what changed since the last search.
        case checking
        /// First search in this chat: reading all of it.
        case reading
        case current
        /// The server couldn't be reached. Searches what's on the device.
        case offline
        /// The server refused, for example because the user was just removed. Not searched.
        case failed

        var isSearched: Bool { self != .checking && self != .failed }
    }

    private(set) var results: [MessageSearchResult] = []
    private(set) var hasMoreResults = false
    /// What `results` are for.
    private(set) var resultsQuery: MessageSearchQuery?
    /// More results may be on their way.
    var isWorking: Bool {
        resultsQuery != query || states.values.contains { $0 == .checking || $0 == .reading }
    }
    /// Some chats couldn't be read completely.
    var isIncomplete: Bool { states.values.contains { $0 == .offline || $0 == .failed } }

    private(set) var query: MessageSearchQuery?
    private var states: [String: ChatState] = [:]

    @ObservationIgnored private var uid: String?
    @ObservationIgnored private var chatIds: Set<String> = []
    @ObservationIgnored private var indexes: [String: ChatSearchIndex] = [:]
    @ObservationIgnored private var unsaved: Set<String> = []
    @ObservationIgnored private var syncTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var listeners: [String: [() -> Void]] = [:]
    @ObservationIgnored private var unconfirmed: [String: Set<MessageChange>] = [:]
    /// Tells a chat's current listeners from earlier ones.
    @ObservationIgnored private var listenIds: [String: Int] = [:]
    @ObservationIgnored private var listenCount = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    @ObservationIgnored private let source: MessageSearchSource
    @ObservationIgnored private let store: MessageSearchStore
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let offlineDelay: Duration

    /// Server times of messages aren't exactly in the order they were saved, so changes from a
    /// little before the last known one are read again.
    static let overlap: TimeInterval = 120

    init(
        source: MessageSearchSource = ChatRepository(),
        store: MessageSearchStore = MessageSearchStore(),
        debounce: Duration = .milliseconds(200),
        offlineDelay: Duration = .seconds(4)
    ) {
        self.source = source
        self.store = store
        self.debounce = debounce
        self.offlineDelay = offlineDelay
    }

    /// Searches the chats the user is in. Call for every change of the text or the chat list.
    func search(_ text: String, uid: String, chatIds: Set<String>) {
        guard let newQuery = MessageSearchQuery(text) else {
            stop()
            return
        }
        if self.uid != uid { reset() }
        let isStarting = query == nil
        self.uid = uid
        let chatsChanged = self.chatIds != chatIds
        for chatId in self.chatIds.subtracting(chatIds) { drop(chatId) }
        self.chatIds = chatIds
        if isStarting || chatsChanged {
            let store = store
            Task.detached(priority: .utility) { store.removeAll(exceptUid: uid, chatIds: chatIds) }
        }
        let queryChanged = query != newQuery
        query = newQuery
        for chatId in chatIds where listeners[chatId] == nil {
            if syncTasks[chatId] == nil {
                startSync(chatId)
            } else if states[chatId] == nil {
                // Closed and opened again while it was starting.
                states[chatId] = .checking
            }
        }
        if queryChanged || chatsChanged { updateResults() }
    }

    /// The search was closed. Chats being read for the first time are still finished, so
    /// that work isn't lost.
    func stop() {
        searchTask?.cancel()
        searchTask = nil
        query = nil
        resultsQuery = nil
        results = []
        hasMoreResults = false
        for chatId in Array(listeners.keys) { stopListening(chatId) }
        for (chatId, state) in states where state != .reading { states[chatId] = nil }
        for chatId in unsaved { save(chatId) }
    }

    /// Another account, or none.
    func reset() {
        unsaved = []
        stop()
        syncTasks.values.forEach { $0.cancel() }
        syncTasks = [:]
        states = [:]
        indexes = [:]
        chatIds = []
        uid = nil
    }

    // MARK: - Reading messages

    private func startSync(_ chatId: String) {
        guard let uid else { return }
        states[chatId] = .checking
        syncTasks[chatId] = Task { [weak self] in
            await self?.sync(chatId, uid: uid)
            // Cancelled means another account or no longer in the chat; it isn't ours to clear.
            if !Task.isCancelled { self?.syncTasks[chatId] = nil }
        }
    }

    private func sync(_ chatId: String, uid: String) async {
        if indexes[chatId] == nil {
            let store = store
            let saved = await Task.detached(priority: .userInitiated) {
                store.load(uid: uid, chatId: chatId)
            }.value
            guard !Task.isCancelled else { return }
            indexes[chatId] = saved ?? ChatSearchIndex()
        }
        if indexes[chatId]?.progress == nil {
            states[chatId] = .reading
            do {
                try await readAll(chatId)
            } catch MessageSearchError.notAllowed {
                guard !Task.isCancelled else { return }
                indexes[chatId] = nil
                states[chatId] = query == nil ? nil : .failed
                updateResults()
                return
            } catch {
                guard !Task.isCancelled else { return }
                let onDevice = await source.messagesOnDevice(chatId: chatId)
                guard !Task.isCancelled else { return }
                // Without `progress`, so the next search reads the whole chat.
                indexes[chatId]?.apply(onDevice)
                states[chatId] = query == nil ? nil : .offline
                updateResults()
                return
            }
            guard !Task.isCancelled else { return }
            save(chatId)
        }
        guard query != nil else {
            states[chatId] = nil
            return
        }
        listen(chatId)
    }

    private func readAll(_ chatId: String) async throws {
        var page = try await source.searchPage(chatId: chatId)
        // Everything up to here is in this page or, as it was then or later, in the next ones.
        let latest = page.messages
            .flatMap { message in MessageChange.allCases.compactMap { $0.date(of: message) } }
            .max() ?? .distantPast
        while true {
            try Task.checkCancellation()
            if indexes[chatId]?.apply(page.messages) == true { updateResults() }
            guard let next = page.next else { break }
            page = try await next()
        }
        indexes[chatId]?.progress = ChatSearchIndex.Progress(allBefore: latest)
    }

    // MARK: - Changes since then

    private func listen(_ chatId: String) {
        guard let progress = indexes[chatId]?.progress else { return }
        if states[chatId] != .reading { states[chatId] = .checking }
        unconfirmed[chatId] = Set(MessageChange.allCases)
        listeners[chatId] = []
        for change in MessageChange.allCases {
            let from = max(progress[change].addingTimeInterval(-Self.overlap), Date(timeIntervalSince1970: 0))
            let stop = source.listenToChanges(chatId: chatId, change: change, from: from) { [weak self] result in
                MainActor.assumeIsolated {
                    self?.received(result, change: change, chatId: chatId)
                }
            }
            // An error may already have ended it.
            guard listeners[chatId] != nil else {
                stop()
                return
            }
            listeners[chatId]?.append(stop)
        }
        let delay = offlineDelay
        listenCount += 1
        let listenId = listenCount
        listenIds[chatId] = listenId
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.listenIds[chatId] == listenId, self.unconfirmed[chatId]?.isEmpty == false else { return }
            self.states[chatId] = .offline
            self.updateResults()
        }
    }

    private func received(_ result: Result<MessageChangeSnapshot, Error>, change: MessageChange, chatId: String) {
        guard listeners[chatId] != nil else { return }
        guard case .success(let snapshot) = result else {
            // Tried again when the search text changes.
            stopListening(chatId)
            states[chatId] = .failed
            updateResults()
            return
        }
        // What the server hasn't accepted yet could still be refused, but don't keep showing
        // something the user just deleted.
        let accepted = snapshot.messages.filter { $0.isDeleted || !snapshot.pendingIds.contains($0.id) }
        var needsUpdate = false
        if indexes[chatId]?.apply(accepted) == true {
            unsaved.insert(chatId)
            needsUpdate = true
        }
        if !snapshot.isFromCache {
            let latest = snapshot.messages
                .filter { !snapshot.pendingIds.contains($0.id) }
                .compactMap { change.date(of: $0) }
                .max()
            if let latest, let known = indexes[chatId]?.progress?[change], latest > known {
                indexes[chatId]?.progress?[change] = latest
                unsaved.insert(chatId)
            }
            unconfirmed[chatId]?.remove(change)
            if unconfirmed[chatId]?.isEmpty == true, states[chatId] != .current {
                states[chatId] = .current
                needsUpdate = true
                if unsaved.contains(chatId) { save(chatId) }
            }
        }
        if needsUpdate { updateResults() }
    }

    private func stopListening(_ chatId: String) {
        let stops = listeners.removeValue(forKey: chatId) ?? []
        unconfirmed[chatId] = nil
        listenIds[chatId] = nil
        stops.forEach { $0() }
    }

    /// The user is no longer in this chat.
    private func drop(_ chatId: String) {
        syncTasks.removeValue(forKey: chatId)?.cancel()
        stopListening(chatId)
        states[chatId] = nil
        indexes[chatId] = nil
        unsaved.remove(chatId)
    }

    private func save(_ chatId: String) {
        unsaved.remove(chatId)
        guard let uid, let index = indexes[chatId], index.progress != nil else { return }
        let store = store
        Task.detached(priority: .utility) { store.save(index, uid: uid, chatId: chatId) }
    }

    // MARK: - Results

    private func updateResults() {
        searchTask?.cancel()
        guard let query else { return }
        let delay = debounce
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            let chats = self.indexes
                .filter { self.chatIds.contains($0.key) && self.states[$0.key]?.isSearched == true }
                .mapValues(\.messages)
            let search = Task.detached(priority: .userInitiated) {
                MessageSearchLogic.results(for: query, in: chats)
            }
            let found = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            guard !Task.isCancelled else { return }
            self.results = found.results
            self.hasMoreResults = found.hasMore
            self.resultsQuery = query
        }
    }
}
