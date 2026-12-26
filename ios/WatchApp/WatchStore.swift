import Foundation
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit

/// The watch's side of the conversation with the iPhone app. See `WatchLink`.
@MainActor
@Observable
final class WatchStore {
    static let shared = WatchStore()

    private(set) var inbox: WatchInbox
    private(set) var images: [String: Data] = [:]
    /// The iPhone answers right now.
    private(set) var isReachable = false
    /// The chat on screen could not be loaded.
    private(set) var unavailableChatId: String?
    var errorMessage: String?
    /// The open chat, if any.
    var path: [String] = []

    @ObservationIgnored private let link = Link()
    @ObservationIgnored private var imagesLoading: Set<String> = []
    @ObservationIgnored private var refreshTasks: [WKWatchConnectivityRefreshBackgroundTask] = []
    private static let maxImages = 60

    private init() {
        inbox = Self.load()
        link.onResponse = { [weak self] response in self?.receive(response) }
        link.onStateChange = { [weak self] in self?.connectionChanged() }
    }

    func activate() { link.activate() }

    // MARK: - Asking the iPhone

    func refresh() {
        guard link.session.isReachable else { return }
        link.ask(.snapshot)
    }

    /// Keeps the open chat up to date until its screen goes away. The iPhone sends changes by
    /// itself as long as it was asked recently.
    func follow(chatId: String) async {
        unavailableChatId = nil
        while !Task.isCancelled {
            if link.session.isReachable { link.ask(.thread(chatId: chatId)) }
            try? await Task.sleep(for: .seconds(15))
        }
    }

    func loadImage(messageId: String, chatId: String) async {
        guard images[messageId] == nil, link.session.isReachable,
              imagesLoading.insert(messageId).inserted else { return }
        defer { imagesLoading.remove(messageId) }
        guard case .image(let data?)? = await link.answer(to: .image(chatId: chatId, messageId: messageId)) else {
            return
        }
        if images.count >= Self.maxImages { images = [:] }
        images[messageId] = data
    }

    func send(_ text: String, chatId: String) {
        guard let message = inbox.write(text, chatId: chatId) else { return }
        save()
        WKInterfaceDevice.current().play(.click)
        deliver(message)
    }

    private func deliver(_ message: WatchOutgoing) {
        guard link.session.isReachable else { return queue(message) }
        Task {
            if let answer = await link.answer(to: .send(message)) {
                receive(answer)
            } else {
                // Maybe the iPhone did get it. It knows the ID, so it won't send it twice.
                queue(message)
            }
        }
    }

    private func queue(_ message: WatchOutgoing) {
        link.queue(.send(message))
        inbox.markQueued(message.id)
        save()
    }

    func discard(_ messageId: String) {
        inbox.discard(messageId)
        save()
    }

    func react(_ emoji: String, to messageId: String, in chatId: String) {
        guard link.session.isReachable else {
            errorMessage = "Your iPhone isn't connected. Try again when it's nearby."
            return
        }
        guard let change = inbox.toggleReaction(emoji, messageId: messageId, chatId: chatId) else { return }
        Task {
            if await link.answer(to: .react(change)) != .reacted(true) {
                errorMessage = "Couldn't save your reaction."
                link.ask(.thread(chatId: chatId))
            }
        }
    }

    func open(chatId: String) {
        if path != [chatId] { path = [chatId] }
    }

    // MARK: - Hearing from the iPhone

    private func receive(_ response: WatchResponse) {
        switch response {
        case .snapshot(let snapshot):
            let previousUid = inbox.uid
            guard inbox.apply(snapshot) else { return }
            if snapshot.uid != previousUid {
                images = [:]
                path = []
            }
            showUnread(WatchUnreadStore.Unread(count: snapshot.unreadCount, madeAt: snapshot.madeAt))
        case .thread(let thread):
            guard inbox.apply(thread) else { return }
            if unavailableChatId == thread.chatId { unavailableChatId = nil }
        case .sent(let messageId, let result):
            inbox.finish(messageId, result)
            if result == .failed { WKInterfaceDevice.current().play(.failure) }
        case .unread(let count, let madeAt):
            showUnread(WatchUnreadStore.Unread(count: count, madeAt: madeAt))
            return
        case .unavailable(let chatId):
            unavailableChatId = chatId
            return
        case .image, .reacted:
            return
        }
        save()
    }

    func showUnread(_ unread: WatchUnreadStore.Unread) {
        if WatchUnreadStore.save(unread) {
            WidgetCenter.shared.reloadTimelines(ofKind: WatchUnreadStore.widgetKind)
        }
    }

    private func connectionChanged() {
        let wasReachable = isReachable
        isReachable = link.session.isReachable
        if link.session.activationState == .activated, !hasResumed {
            hasResumed = true
            inbox.interrupted.forEach(queue)
        }
        if isReachable, !wasReachable {
            refresh()
            if let chatId = path.last { link.ask(.thread(chatId: chatId)) }
        }
        finishRefreshTasks()
    }

    @ObservationIgnored private var hasResumed = false

    func finishWhenDelivered(_ task: WKWatchConnectivityRefreshBackgroundTask) {
        refreshTasks.append(task)
        finishRefreshTasks()
    }

    private func finishRefreshTasks() {
        guard link.session.activationState == .activated, !link.session.hasContentPending else { return }
        refreshTasks.forEach { $0.setTaskCompletedWithSnapshot(false) }
        refreshTasks = []
    }

    // MARK: - Saving

    private static let file = URL.applicationSupportDirectory.appending(path: "inbox.json")

    private static func load() -> WatchInbox {
        guard let data = try? Data(contentsOf: file) else { return WatchInbox() }
        return (try? JSONDecoder().decode(WatchInbox.self, from: data)) ?? WatchInbox()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(inbox) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// WatchConnectivity calls back on its own queue; this passes everything on to the main actor.
private final class Link: NSObject, WCSessionDelegate, @unchecked Sendable {
    let session = WCSession.default
    @MainActor var onResponse: ((WatchResponse) -> Void)?
    @MainActor var onStateChange: (() -> Void)?

    func activate() {
        session.delegate = self
        session.activate()
    }

    /// The answer comes in through `onResponse`.
    func ask(_ request: WatchRequest) {
        session.sendMessage(WatchLink.encode(request), replyHandler: { self.receive($0) }, errorHandler: { _ in })
    }

    /// nil when the iPhone couldn't be reached or didn't answer.
    func answer(to request: WatchRequest) async -> WatchResponse? {
        await withCheckedContinuation { continuation in
            session.sendMessage(WatchLink.encode(request), replyHandler: {
                continuation.resume(returning: WatchLink.decode(WatchResponse.self, from: $0))
            }, errorHandler: { _ in
                continuation.resume(returning: nil)
            })
        }
    }

    /// Reaches the iPhone when it is nearby again, also if this app was closed by then.
    func queue(_ request: WatchRequest) {
        session.transferUserInfo(WatchLink.encode(request))
    }

    private func receive(_ dictionary: [String: Any]) {
        let response = WatchLink.decode(WatchResponse.self, from: dictionary)
        Task { @MainActor in
            if let response { self.onResponse?(response) }
            self.onStateChange?()
        }
    }

    func session(
        _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?
    ) {
        // The last chat list, also when it came in while the app wasn't running.
        receive(session.receivedApplicationContext)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.onStateChange?() }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo)
    }
}
