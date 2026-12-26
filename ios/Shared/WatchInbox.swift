import Foundation

/// What the watch knows: the last chat list and messages the iPhone sent, and the messages written
/// here that aren't in them yet. Kept on the watch, so chats can be read without the iPhone.
struct WatchInbox: Codable, Equatable {
    struct Outgoing: Codable, Equatable {
        var message: WatchOutgoing
        /// nil once the server has it, until the chat's messages include it.
        var status: WatchMessage.Status?
    }

    private static let maxThreads = 12

    private(set) var snapshot: WatchSnapshot?
    private(set) var threads: [String: WatchThread] = [:]
    private(set) var outgoing: [Outgoing] = []

    var uid: String? { snapshot?.uid }
    var chats: [WatchChat] { snapshot?.chats ?? [] }

    func chat(_ id: String) -> WatchChat? { chats.first { $0.id == id } }

    /// Returns false for a snapshot that is older than the one already here.
    @discardableResult
    mutating func apply(_ new: WatchSnapshot) -> Bool {
        if let snapshot, new.madeAt < snapshot.madeAt { return false }
        if new.uid != uid {
            // Someone else's messages must not stay on the watch.
            threads = [:]
            outgoing = []
        }
        snapshot = new
        return true
    }

    @discardableResult
    mutating func apply(_ thread: WatchThread) -> Bool {
        guard uid != nil else { return false }
        if let old = threads[thread.chatId], thread.madeAt < old.madeAt { return false }
        threads[thread.chatId] = thread
        if threads.count > Self.maxThreads,
           let oldest = threads.values.min(by: { $0.madeAt < $1.madeAt }) {
            threads[oldest.chatId] = nil
        }
        let ids = Set(thread.messages.map(\.id))
        let start = thread.messages.first?.date ?? .distantPast
        outgoing.removeAll { item in
            guard item.message.chatId == thread.chatId else { return false }
            if ids.contains(item.message.id) { return true }
            // Sent, and so long ago that the newest messages don't include it.
            return item.status == nil && item.message.date < start
        }
        return true
    }

    /// The chat's messages with the ones on their way at the end. nil before any were loaded.
    func messages(in chatId: String) -> [WatchMessage]? {
        let waiting = outgoing.filter { $0.message.chatId == chatId }.map {
            WatchMessage(
                id: $0.message.id, isMine: true, canReact: false, text: $0.message.text,
                date: $0.message.date, status: $0.status
            )
        }
        guard let thread = threads[chatId] else { return waiting.isEmpty ? nil : waiting }
        return thread.messages + waiting
    }

    /// The new message to hand to the iPhone, or nil when there is nothing to send.
    mutating func write(
        _ text: String, chatId: String, id: String = WatchLink.newMessageId(), at date: Date = Date()
    ) -> WatchOutgoing? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uid, !text.isEmpty else { return nil }
        let message = WatchOutgoing(id: id, uid: uid, chatId: chatId, text: text, date: date)
        outgoing.append(Outgoing(message: message, status: .sending))
        return message
    }

    mutating func markQueued(_ messageId: String) {
        setStatus(.queued, messageId)
    }

    mutating func finish(_ messageId: String, _ result: WatchSendResult) {
        switch result {
        case .sent: setStatus(nil, messageId)
        case .waiting: setStatus(.queued, messageId)
        case .failed: setStatus(.failed, messageId)
        }
    }

    private mutating func setStatus(_ status: WatchMessage.Status?, _ messageId: String) {
        guard let index = outgoing.firstIndex(where: { $0.message.id == messageId }) else { return }
        outgoing[index].status = status
    }

    /// Takes a message that couldn't be sent off the screen.
    mutating func discard(_ messageId: String) {
        outgoing.removeAll { $0.message.id == messageId }
    }

    /// Messages the app was closed on before it heard from the iPhone.
    var interrupted: [WatchOutgoing] {
        outgoing.filter { $0.status == .sending }.map(\.message)
    }

    /// What tapping `emoji` changes, already shown before the iPhone confirms it.
    mutating func toggleReaction(_ emoji: String, messageId: String, chatId: String) -> WatchReactionChange? {
        guard let uid, var thread = threads[chatId],
              let index = thread.messages.firstIndex(where: { $0.id == messageId }) else { return nil }
        var reactions = thread.messages[index].reactions
        let mine = reactions.first(where: \.isMine)?.emoji
        if let mine, let old = reactions.firstIndex(where: { $0.emoji == mine }) {
            reactions[old].count -= 1
            reactions[old].isMine = false
        }
        let next = mine == emoji ? nil : emoji
        if let next {
            if let new = reactions.firstIndex(where: { $0.emoji == next }) {
                reactions[new].count += 1
                reactions[new].isMine = true
            } else {
                reactions.append(WatchReaction(emoji: next, count: 1, isMine: true))
            }
        }
        reactions.removeAll { $0.count <= 0 }
        thread.messages[index].reactions = reactions
        threads[chatId] = thread
        return WatchReactionChange(uid: uid, chatId: chatId, messageId: messageId, emoji: next)
    }
}
