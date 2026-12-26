import Foundation

/// Answers what the Apple Watch app asks for. Works with the app only running in the background,
/// where nothing is on screen and no chat list is loaded.
@MainActor
final class WatchRequestHandler {
    struct Actions {
        var currentUid: () -> String?
        var snapshot: (_ uid: String) async -> WatchSnapshot?
        /// Marks the chat read too; see `WatchThreadFeed`.
        var thread: (_ chatId: String, _ uid: String) async -> WatchThread?
        var image: (_ chatId: String, _ messageId: String) async -> Data?
        var send: (WatchOutgoing) async -> NotificationReplySender.Outcome
        /// False when the server refused it.
        var react: (_ chatId: String, _ messageId: String, _ uid: String, Tapback?) async -> Bool
    }

    private static let handledKey = "circumvent.watchMessages"
    private static let maxHandled = 50

    private let actions: Actions
    private let defaults: UserDefaults
    /// Messages being sent right now. The watch hands one over again when it got no answer.
    private var sending: [String: Task<WatchSendResult, Never>] = [:]

    init(defaults: UserDefaults = .standard, actions: Actions) {
        self.defaults = defaults
        self.actions = actions
    }

    func answer(_ request: WatchRequest) async -> WatchResponse {
        guard let uid = actions.currentUid() else {
            switch request {
            case .send(let message): return .sent(messageId: message.id, .failed)
            case .react: return .reacted(false)
            default: return .snapshot(WatchSnapshot(uid: nil, madeAt: Date()))
            }
        }
        switch request {
        case .snapshot:
            return await actions.snapshot(uid).map(WatchResponse.snapshot) ?? .unavailable(chatId: nil)
        case .thread(let chatId):
            return await actions.thread(chatId, uid).map(WatchResponse.thread) ?? .unavailable(chatId: chatId)
        case .image(let chatId, let messageId):
            return .image(await actions.image(chatId, messageId))
        case .send(let message):
            guard message.uid == uid else { return .sent(messageId: message.id, .failed) }
            return .sent(messageId: message.id, await send(message))
        case .react(let change):
            guard change.uid == uid else { return .reacted(false) }
            let tapback = change.emoji.flatMap(Tapback.init(rawValue:))
            // An emoji this version doesn't know must not take the old reaction away.
            guard change.emoji == nil || tapback != nil else { return .reacted(false) }
            return .reacted(await actions.react(change.chatId, change.messageId, uid, tapback))
        }
    }

    private func send(_ message: WatchOutgoing) async -> WatchSendResult {
        if let task = sending[message.id] { return await task.value }
        if let result = handled[message.id].flatMap(WatchSendResult.init(rawValue:)) { return result }
        // Before sending: if the app is stopped halfway, Firestore or the reply sender still has it.
        remember(message.id, .waiting)
        let task = Task { () -> WatchSendResult in
            switch await actions.send(message) {
            case .sent: return .sent
            case .waiting: return .waiting
            case .failed, .unavailable: return .failed
            }
        }
        sending[message.id] = task
        let result = await task.value
        sending[message.id] = nil
        remember(message.id, result)
        return result
    }

    /// Message ID and how it went, in the order they came in.
    private var log: [[String]] { defaults.array(forKey: Self.handledKey) as? [[String]] ?? [] }

    private var handled: [String: String] {
        log.reduce(into: [:]) { if $1.count == 2 { $0[$1[0]] = $1[1] } }
    }

    private func remember(_ id: String, _ result: WatchSendResult) {
        let entries = log.filter { $0.first != id } + [[id, result.rawValue]]
        defaults.set(Array(entries.suffix(Self.maxHandled)), forKey: Self.handledKey)
    }
}
