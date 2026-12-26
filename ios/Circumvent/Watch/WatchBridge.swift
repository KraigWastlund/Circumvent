import FirebaseAuth
import UIKit
import WatchConnectivity

/// The iPhone's side of the conversation with the Apple Watch app. See `WatchLink`.
@MainActor
final class WatchBridge {
    static let shared = WatchBridge()

    /// What the chat list shows. From `AppSession` while the app's screens are loaded, otherwise
    /// read when the watch asks.
    private struct Source {
        var uid: String
        var chats: [Chat]
        var own: UserProfile?
        var profiles: [String: PublicProfile]
        /// `AppSession` keeps it up to date.
        var isLive: Bool
    }

    private let link = WatchPhoneLink()
    private let chats = ChatRepository()
    private let users = UserRepository()
    private lazy var handler = WatchRequestHandler(actions: actions)
    private var source: Source?
    private var feed: WatchThreadFeed?
    private var feedTimer: Task<Void, Never>?
    private var publishing: Task<Void, Never>?
    private var lastSnapshot: WatchSnapshot?
    private var lastUnread: Int?

    private init() {
        link.answer = { [weak self] request in
            guard let self else { return .unavailable(chatId: nil) }
            let task = BackgroundTask(name: "Apple Watch")
            defer { task.end() }
            return await self.handler.answer(request)
        }
        link.onWatchChange = { [weak self] in
            // A watch or watch app that is new here has nothing yet.
            self?.lastSnapshot = nil
            self?.lastUnread = nil
            self?.publish()
        }
    }

    /// At every launch, also in the background: the watch wakes the app to ask something.
    func activate() { link.activate() }

    // MARK: - From the app

    /// The chat list, a name or a color changed.
    func update(uid: String, chats: [Chat], own: UserProfile?, profiles: [String: PublicProfile]) {
        var profiles = profiles
        if let own { profiles[uid] = PublicProfile(own) }
        source = Source(uid: uid, chats: chats, own: own, profiles: profiles, isLive: true)
        publish()
    }

    /// Nothing of the person who signed out stays on the watch.
    func signedOut() {
        source = nil
        stopFeed()
        publish()
    }

    /// The app icon badge changed. From a push, the number is newer than the chat list here.
    func unreadChanged(_ count: Int) {
        guard link.hasWatchApp, count != lastUnread else { return }
        lastUnread = count
        link.sendUnread(count)
    }

    /// For a push that woke the app: returns once the count is on its way.
    func deliverUnread(_ count: Int) async {
        guard await link.waitUntilActive() else { return }
        unreadChanged(count)
    }

    /// Soon, so that several changes at once are sent together.
    private func publish() {
        publishing?.cancel()
        publishing = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, link.hasWatchApp else { return }
            guard let source else {
                // Not when the iPhone only hasn't loaded anything yet.
                if Auth.auth().currentUser == nil {
                    send(WatchSnapshot(uid: nil, madeAt: Date()))
                }
                return
            }
            send(snapshot(of: source))
            if let feed, feed.isWatched, let thread = thread(of: feed) { link.push(.thread(thread)) }
        }
    }

    private func send(_ snapshot: WatchSnapshot) {
        if let lastSnapshot, lastSnapshot.hasSameContent(as: snapshot) { return }
        if link.sendContext(.snapshot(snapshot)) { lastSnapshot = snapshot }
        // The snapshot doesn't wake the watch app; this does, for its complication.
        unreadChanged(snapshot.unreadCount)
        link.push(.snapshot(snapshot))
    }

    private func snapshot(of source: Source) -> WatchSnapshot {
        WatchPayloads.snapshot(uid: source.uid, chats: source.chats, own: source.own, profiles: source.profiles)
    }

    // MARK: - From the watch

    private var actions: WatchRequestHandler.Actions {
        WatchRequestHandler.Actions(
            currentUid: { Auth.auth().currentUser?.uid },
            snapshot: { [weak self] uid in
                guard let self, let source = await self.loadSource(uid: uid) else { return nil }
                return self.snapshot(of: source)
            },
            thread: { [weak self] in await self?.openThread(chatId: $0, uid: $1) },
            image: { [weak self] in await self?.image(chatId: $0, messageId: $1) },
            send: { message in
                await NotificationReplySender.shared.send(
                    message.text, chatId: message.chatId, uid: message.uid, messageId: message.id
                )
            },
            react: { await MessageReactionSender.set($3, chatId: $0, messageId: $1, uid: $2) }
        )
    }

    /// Reads the chats when no screen of the app keeps them up to date.
    private func loadSource(uid: String) async -> Source? {
        if let source, source.uid == uid, source.isLive { return source }
        guard let list = try? await chats.fetchChats(uid: uid) else {
            return source?.uid == uid ? source : nil
        }
        let sorted = ChatIdentity.sortedChats(list)
        var profiles = source?.uid == uid ? source?.profiles ?? [:] : [:]
        var own = source?.uid == uid ? source?.own : nil
        if own == nil { own = try? await users.fetchProfile(uid: uid) }
        let shown = sorted.filter { !$0.isHidden(for: uid) }.prefix(WatchLink.maxChats)
        let missing = Set(shown.flatMap(\.memberIds)).subtracting(profiles.keys)
        await withTaskGroup(of: (String, PublicProfile?).self) { group in
            for id in missing {
                group.addTask { [users] in (id, try? await users.fetchPublicProfile(uid: id)) }
            }
            for await (id, profile) in group { profiles[id] = profile }
        }
        if let own { profiles[uid] = PublicProfile(own) }
        // The app's screens may have loaded, or the person signed out, in the meantime.
        if let source, source.isLive { return source.uid == uid ? source : nil }
        guard Auth.auth().currentUser?.uid == uid else { return nil }
        let loaded = Source(uid: uid, chats: sorted, own: own, profiles: profiles, isLive: false)
        source = loaded
        return loaded
    }

    private func chat(_ chatId: String) -> Chat? {
        source?.chats.first { $0.id == chatId }
    }

    private func openThread(chatId: String, uid: String) async -> WatchThread? {
        // One read of the chats when nothing keeps them up to date, not one per question.
        if source?.uid != uid || chat(chatId) == nil { _ = await loadSource(uid: uid) }
        guard chat(chatId) != nil else { return nil }
        let feed = follow(chatId: chatId, uid: uid)
        await feed.load()
        // Offline, with nothing of this chat on the iPhone. That isn't an empty chat.
        guard feed.isLoaded || !feed.messages.isEmpty else { return nil }
        guard feed === self.feed else { return thread(of: feed) }
        await markRead(feed)
        return thread(of: feed)
    }

    private func thread(of feed: WatchThreadFeed) -> WatchThread? {
        guard let source, source.uid == feed.uid, let chat = chat(feed.chatId) else { return nil }
        return WatchPayloads.thread(chat: chat, messages: feed.messages, uid: feed.uid, profiles: source.profiles)
    }

    private func follow(chatId: String, uid: String) -> WatchThreadFeed {
        if let feed, feed.chatId == chatId, feed.uid == uid {
            feed.asked()
            return feed
        }
        stopFeed()
        let feed = WatchThreadFeed(chatId: chatId, uid: uid) { [weak self] feed in
            guard let self, feed === self.feed, feed.isWatched else { return }
            if let thread = self.thread(of: feed) { self.link.push(.thread(thread)) }
            Task { await self.markRead(feed) }
        }
        self.feed = feed
        feedTimer = Task { [weak self] in
            while !Task.isCancelled, feed.isWatched { try? await Task.sleep(for: .seconds(5)) }
            guard !Task.isCancelled else { return }
            self?.stopFeed()
        }
        return feed
    }

    private func stopFeed() {
        feedTimer?.cancel()
        feedTimer = nil
        feed?.stop()
        feed = nil
    }

    private func markRead(_ feed: WatchThreadFeed) async {
        guard feed.isLoaded, let chat = chat(feed.chatId) else { return }
        PushNotificationService.shared.clearNotifications(openedChatId: feed.chatId)
        guard await feed.markRead(chat), var source, source.uid == feed.uid,
              let index = source.chats.firstIndex(where: { $0.id == feed.chatId }) else { return }
        // `AppSession` hears it from the server, but maybe isn't there.
        // The times it was read up to, not this iPhone's clock, which can differ from the server's.
        source.chats[index].lastReadAt[feed.uid] = [
            source.chats[index].lastReadAt[feed.uid], chat.lastMessageAt, chat.markedUnreadAt[feed.uid],
            feed.messages.last?.createdAt
        ].compactMap { $0 }.max()
        self.source = source
        PushNotificationService.shared.updateBadge(
            count: ReadReceiptLogic.badgeCount(chats: source.chats, currentUid: feed.uid)
        )
        publish()
    }

    private func image(chatId: String, messageId: String) async -> Data? {
        guard let feed, feed.chatId == chatId,
              let message = feed.messages.first(where: { $0.id == messageId }) else { return nil }
        if message.isGif, let url = message.gif.flatMap({ URL(string: $0.url) }) {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return WatchImage.jpeg(from: data)
        }
        guard message.isMedia, let path = message.previewImagePath,
              let image = await MediaImageCache.shared.image(for: path),
              let data = image.jpegData(compressionQuality: 0.9) else { return nil }
        return WatchImage.jpeg(from: data)
    }
}

enum WatchImage {
    /// Leaves room for the JSON around it, which makes it a third larger.
    static let maxBytes = 38_000

    /// Small enough for one WatchConnectivity message. For a GIF, its first picture.
    static func jpeg(from data: Data) -> Data? {
        for pixels in [320, 240, 160, 100] {
            guard let small = DirectMessageNotification.thumbnail(from: data, maxPixels: pixels) else { return nil }
            if small.count <= maxBytes { return small }
        }
        return nil
    }
}

/// WatchConnectivity calls back on its own queue; this passes everything on to the main actor.
private final class WatchPhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    /// nil on an iPad.
    private let session: WCSession? = WCSession.isSupported() ? .default : nil
    @MainActor var answer: ((WatchRequest) async -> WatchResponse)?
    @MainActor var onWatchChange: (() -> Void)?

    func activate() {
        session?.delegate = self
        session?.activate()
    }

    var hasWatchApp: Bool {
        guard let session else { return false }
        return session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }

    func waitUntilActive() async -> Bool {
        guard let session else { return false }
        let deadline = Date().addingTimeInterval(5)
        while session.activationState != .activated, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return hasWatchApp
    }

    /// Replaces the last one the watch hasn't picked up yet.
    func sendContext(_ response: WatchResponse) -> Bool {
        guard let session, hasWatchApp else { return false }
        return (try? session.updateApplicationContext(WatchLink.encode(response))) != nil
    }

    /// Only while the watch app is open.
    func push(_ response: WatchResponse) {
        guard let session, hasWatchApp, session.isReachable else { return }
        session.sendMessage(WatchLink.encode(response), replyHandler: nil, errorHandler: { _ in })
    }

    /// Wakes the watch app when its complication is on the watch face. Otherwise the count goes
    /// along the next time the watch app runs.
    func sendUnread(_ count: Int) {
        guard let session, hasWatchApp else { return }
        for transfer in session.outstandingUserInfoTransfers {
            if case .unread? = WatchLink.decode(WatchResponse.self, from: transfer.userInfo) { transfer.cancel() }
        }
        session.transferCurrentComplicationUserInfo(WatchLink.encode(WatchResponse.unread(count: count, madeAt: Date())))
    }

    func session(
        _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?
    ) {
        Task { @MainActor in self.onWatchChange?() }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.onWatchChange?() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch was put on.
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(
        _ session: WCSession, didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        guard let request = WatchLink.decode(WatchRequest.self, from: message) else { return replyHandler([:]) }
        Task { @MainActor in
            replyHandler(WatchLink.encode(await self.answer?(request) ?? .unavailable(chatId: nil)))
        }
    }

    /// Messages written while the iPhone wasn't nearby.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let request = WatchLink.decode(WatchRequest.self, from: userInfo) else { return }
        Task { @MainActor in
            guard let response = await self.answer?(request), case .sent = response else { return }
            session.transferUserInfo(WatchLink.encode(response))
        }
    }
}
