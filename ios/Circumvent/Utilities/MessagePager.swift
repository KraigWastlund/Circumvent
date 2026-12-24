import Foundation
import FirebaseFirestore

/// Position of a message in its chat's `createdAt` order.
struct MessageCursor: Equatable {
    let id: String
    /// As the server stored it. A `Date` can't hold it exactly.
    let createdAt: Timestamp
}

/// Which part of a chat one listener covers.
enum MessageRange: Equatable {
    /// The newest messages; the range moves along as messages arrive.
    case newest(limit: Int)
    /// This message and everything after it.
    case from(MessageCursor)
    /// The messages right before this one.
    case before(MessageCursor, limit: Int)
}

struct MessagePageSnapshot {
    /// Oldest first.
    var messages: [Message]
    /// Documents in the range, including any that couldn't be read as a message.
    var documentCount: Int
    /// The first document, or nil when there is none or the server hasn't stamped it yet.
    var oldest: MessageCursor?
    /// The server hasn't confirmed this; the local copy can miss messages.
    var isFromCache: Bool
}

/// Loads a chat from the newest messages back, a page at a time, and keeps every loaded page
/// live, so edits, deletions and reactions also show on older messages.
///
/// The loaded messages never have a gap. The newest page starts as "the newest N", which costs
/// little to open but would let go of its first message when one arrives. Once that happens it
/// becomes "everything from its first message on". Older pages end right before the page after
/// them; messages are never inserted or removed there, so those ranges stay put.
///
/// A page that arrives while the user is scrolling is held until `insertHeldPage()`, because
/// adding rows above a moving list would make it jump or stop.
///
/// `listen` starts a listener and returns how to stop it. Use from the main thread.
final class MessagePager {
    typealias Listen = (MessageRange, @escaping (MessagePageSnapshot) -> Void) -> () -> Void

    static let newestPageSize = 50
    static let olderPageSize = 100

    private struct OlderPage {
        let id: Int
        let end: MessageCursor
        /// Latest snapshot that hasn't been shown yet: from the local copy, or held.
        var waiting: MessagePageSnapshot?
        var isHeld = false
        var messages: [Message] = []
        var oldest: MessageCursor?
        var isLoaded = false
        var isFull = false
    }

    private let newestPageSize: Int
    private let olderPageSize: Int
    private let cacheFallbackDelay: TimeInterval
    private let listen: Listen
    private var canInsertOlder: () -> Bool = { true }
    private var onChange: (_ messages: [Message], _ hasOlder: Bool) -> Void = { _, _ in }

    private var newestMessages: [Message] = []
    /// First document of the newest page, from its latest snapshot.
    private var newestOldest: MessageCursor?
    private var newestIsFull = false
    private var newestIsFromCache = true
    /// Where the newest page starts for good: set once the server confirmed it or an older
    /// page was loaded before it.
    private var newestStart: MessageCursor?
    /// The newest page listens from `newestStart` on instead of to the newest N.
    private var isAnchored = false
    /// Newest first.
    private var olderPages: [OlderPage] = []

    private var isRunning = false
    private var nextId = 0
    private var newestListenerId = 0
    private var cancelNewest: (() -> Void)?
    private var cancelOlder: [Int: () -> Void] = [:]

    /// - Parameter cacheFallbackDelay: How long an older page waits for the server before the
    ///   local copy is shown.
    init(
        newestPageSize: Int = MessagePager.newestPageSize,
        olderPageSize: Int = MessagePager.olderPageSize,
        cacheFallbackDelay: TimeInterval = 3,
        listen: @escaping Listen
    ) {
        self.newestPageSize = newestPageSize
        self.olderPageSize = olderPageSize
        self.cacheFallbackDelay = cacheFallbackDelay
        self.listen = listen
    }

    deinit { stop() }

    var messages: [Message] {
        olderPages.reversed().flatMap(\.messages) + newestMessages
    }

    var hasOlder: Bool {
        guard let last = olderPages.last else { return newestIsFull }
        return !last.isLoaded || last.isFull
    }

    /// The server confirmed the newest messages; the local copy can miss some.
    var isConfirmed: Bool { !newestIsFromCache }

    var isLoadingOlder: Bool {
        olderPages.last.map { !$0.isLoaded } ?? false
    }

    /// Starts listening. After `stop()` it picks up again with the same pages.
    /// - Parameter canInsertOlder: Whether an older page may be added right now.
    func start(
        canInsertOlder: @escaping () -> Bool = { true },
        onChange: @escaping (_ messages: [Message], _ hasOlder: Bool) -> Void
    ) {
        guard !isRunning else { return }
        self.canInsertOlder = canInsertOlder
        self.onChange = onChange
        isRunning = true
        listenToNewest()
        for page in olderPages { listenToOlder(page) }
    }

    func stop() {
        isRunning = false
        cancelNewest?()
        cancelNewest = nil
        cancelOlder.values.forEach { $0() }
        cancelOlder = [:]
        // They hold on to the view that owns this pager.
        canInsertOlder = { true }
        onChange = { _, _ in }
    }

    /// Loads the page before the oldest loaded message. Does nothing while one is loading or
    /// when the beginning of the chat is loaded.
    func loadOlder() {
        guard isRunning, hasOlder, !isLoadingOlder else { return }
        let end: MessageCursor
        if let last = olderPages.last {
            guard let oldest = last.oldest else { return }
            end = oldest
        } else {
            guard let oldest = newestStart ?? newestOldest else { return }
            newestStart = oldest
            end = oldest
        }
        let page = OlderPage(id: makeId(), end: end)
        olderPages.append(page)
        listenToOlder(page)
    }

    // MARK: - Newest page

    private func listenToNewest() {
        cancelNewest?()
        let id = makeId()
        newestListenerId = id
        let range: MessageRange
        if isAnchored, let newestStart {
            range = .from(newestStart)
        } else {
            range = .newest(limit: newestPageSize)
        }
        let cancel = listen(range) { [weak self] snapshot in
            guard let self, self.isRunning, self.newestListenerId == id else { return }
            self.newestChanged(snapshot)
        }
        // The first snapshot may already have replaced this listener.
        if isRunning, newestListenerId == id { cancelNewest = cancel } else { cancel() }
    }

    private func newestChanged(_ snapshot: MessagePageSnapshot) {
        newestIsFromCache = snapshot.isFromCache
        if isAnchored {
            newestMessages = snapshot.messages
            report()
            return
        }
        if let newestStart, snapshot.documentCount > 0, snapshot.oldest != newestStart {
            // Messages arrived and pushed the first ones out of the newest N. Keep those on
            // screen while the listener that covers all of them takes over.
            let current = Set(snapshot.messages.map(\.id))
            newestMessages = newestMessages.filter { !current.contains($0.id) } + snapshot.messages
            isAnchored = true
            report()
            listenToNewest()
            return
        }
        newestMessages = snapshot.messages
        newestOldest = snapshot.oldest
        // Once the start is known, more messages arriving don't mean there are older ones.
        if newestStart == nil {
            newestIsFull = snapshot.documentCount >= newestPageSize
            if !snapshot.isFromCache { newestStart = snapshot.oldest }
        }
        report()
    }

    // MARK: - Older pages

    private func listenToOlder(_ page: OlderPage) {
        let id = page.id
        let cancel = listen(.before(page.end, limit: olderPageSize)) { [weak self] snapshot in
            guard let self, self.isRunning, let index = self.index(ofPage: id) else { return }
            self.olderChanged(at: index, snapshot)
        }
        if isRunning, index(ofPage: id) != nil { cancelOlder[id] = cancel } else { cancel() }
    }

    private func olderChanged(at index: Int, _ snapshot: MessagePageSnapshot) {
        let page = olderPages[index]
        // The local copy can have holes, so give the server a moment to answer first.
        // Without a connection there is nothing to wait for.
        if !page.isLoaded, !page.isHeld, snapshot.isFromCache, !newestIsFromCache {
            olderPages[index].waiting = snapshot
            if page.waiting == nil { showLocalCopyLater(ofPage: page.id) }
            return
        }
        show(snapshot, at: index)
    }

    private func showLocalCopyLater(ofPage id: Int) {
        let delay = cacheFallbackDelay
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.isRunning, let index = self.index(ofPage: id),
                  !self.olderPages[index].isLoaded, !self.olderPages[index].isHeld,
                  let snapshot = self.olderPages[index].waiting else { return }
            self.show(snapshot, at: index)
        }
    }

    /// Adds the page that arrived while the user was scrolling, if there is one.
    func insertHeldPage() {
        guard isRunning, canInsertOlder(),
              let index = olderPages.firstIndex(where: \.isHeld),
              let snapshot = olderPages[index].waiting else { return }
        show(snapshot, at: index)
    }

    private func show(_ snapshot: MessagePageSnapshot, at index: Int) {
        guard olderPages[index].isLoaded || canInsertOlder() else {
            olderPages[index].waiting = snapshot
            olderPages[index].isHeld = true
            return
        }
        olderPages[index].waiting = nil
        olderPages[index].isHeld = false
        olderPages[index].messages = snapshot.messages
        olderPages[index].oldest = snapshot.oldest
        olderPages[index].isFull = snapshot.documentCount >= olderPageSize
        olderPages[index].isLoaded = true
        // The server filled a hole in the local copy, so the page before this one no longer
        // connects to it. It loads again when scrolled to.
        if index + 1 < olderPages.count, olderPages[index + 1].end != snapshot.oldest {
            for page in olderPages[(index + 1)...] { cancelOlder.removeValue(forKey: page.id)?() }
            olderPages.removeSubrange((index + 1)...)
        }
        report()
    }

    private func index(ofPage id: Int) -> Int? {
        olderPages.firstIndex { $0.id == id }
    }

    private func report() {
        onChange(messages, hasOlder)
    }

    private func makeId() -> Int {
        nextId += 1
        return nextId
    }
}
