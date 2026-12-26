import Foundation
import Observation

/// The favorite chats in the grid above the chat list, and how many go side by side. In
/// `users/{uid}/settings/chatList`, so iPhone and Android show the same.
struct PinnedChats: Codable, Equatable {
    static let defaultColumns = 4
    static let columnChoices = [3, 4, 5]

    /// In the grid's order. Can have chats that aren't in the list right now, such as a deleted
    /// one that comes back with its next message.
    var chatIds: [String] = []
    var columns = defaultColumns

    /// The listed chats in the grid, in its order.
    func pinned(in listed: [Chat]) -> [Chat] {
        let byId = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return chatIds.compactMap { byId[$0] }
    }

    /// The listed chats below the grid.
    func unpinned(in listed: [Chat]) -> [Chat] {
        let pinned = Set(chatIds)
        return listed.filter { !pinned.contains($0.id) }
    }

    /// A new pin goes to the end.
    mutating func setPinned(_ pinned: Bool, chatId: String) {
        if !pinned {
            chatIds.removeAll { $0 == chatId }
        } else if !chatIds.contains(chatId) {
            chatIds.append(chatId)
        }
    }

    /// Puts the chats in `shownOrder`, the ones in the grid, in that order. The others keep their places.
    mutating func reorder(_ shownOrder: [String]) {
        let known = Set(chatIds)
        let shown = shownOrder.filter(known.contains)
        let shownIds = Set(shown)
        var next = shown.makeIterator()
        chatIds = chatIds.map { shownIds.contains($0) ? next.next() ?? $0 : $0 }
    }
}

extension Array {
    /// With the element at `from` moved to `to`.
    func moved(from: Int, to: Int) -> [Element] {
        var copy = self
        copy.insert(copy.remove(at: from), at: to)
        return copy
    }
}

/// How many new messages each unread pinned chat has, for the badge on its avatar. Chats don't
/// store that number, so this listens to their new messages, only while the chat is unread.
@Observable
final class PinnedUnreadCounts {
    /// Listens to a chat's messages after a time (nil for all of them) and returns how to stop.
    /// Reports nil when it failed, which ends it.
    typealias Listen = (_ chatId: String, _ start: Date?, _ onCount: @escaping (Int?) -> Void) -> () -> Void

    /// No more are loaded: the badge then says "99+".
    static let limit = 100

    /// By chat id. Without an entry the number isn't known (yet).
    private(set) var counts: [String: Int] = [:]
    @ObservationIgnored private var running: [String: (start: Date?, stop: () -> Void)] = [:]
    @ObservationIgnored private let listen: Listen

    init(listen: @escaping Listen) {
        self.listen = listen
    }

    /// Call when the chats or the pins change.
    func update(pinned: [Chat], currentUid: String) {
        let unread = pinned.filter { ReadReceiptLogic.isUnread(chat: $0, currentUid: currentUid) }
        let starts = Dictionary(
            unread.map { ($0.id, ReadReceiptLogic.unreadStart(chat: $0, currentUid: currentUid)) },
            uniquingKeysWith: { first, _ in first }
        )
        for (chatId, listener) in running {
            if let start = starts[chatId], start == listener.start { continue }
            end(chatId)
        }
        for (chatId, start) in starts where running[chatId] == nil {
            running[chatId] = (start, {})
            let stop = listen(chatId, start) { [weak self] count in
                // Not from a listener that was replaced.
                guard let self, let current = self.running[chatId], current.start == start else { return }
                guard let count else { return self.end(chatId) }
                if self.counts[chatId] != count { self.counts[chatId] = count }
            }
            running[chatId]?.stop = stop
        }
    }

    func stopAll() {
        running.keys.forEach(end)
    }

    private func end(_ chatId: String) {
        running.removeValue(forKey: chatId)?.stop()
        if counts[chatId] != nil { counts[chatId] = nil }
    }
}

/// What the badge on an unread pinned chat shows.
enum PinnedUnreadBadge: Equatable {
    /// Marked as unread without new messages, or the number isn't known yet.
    case dot
    case count(Int)

    /// Nil for a chat that isn't unread.
    init?(isUnread: Bool, count: Int?) {
        guard isUnread else { return nil }
        self = count.map { $0 > 0 ? .count($0) : .dot } ?? .dot
    }

    /// Nil for the dot.
    var text: String? {
        guard case .count(let count) = self else { return nil }
        return count >= PinnedUnreadCounts.limit ? "\(PinnedUnreadCounts.limit - 1)+" : "\(count)"
    }

    /// For VoiceOver.
    var spokenText: String {
        guard let text else { return "Unread" }
        return "\(text) unread \(self == .count(1) ? "message" : "messages")"
    }
}

/// Keeps the pinned chats on this device, so the grid is there with the first chats.
struct PinnedChatsStore {
    private static let prefix = "circumvent.pinnedChats."
    var defaults: UserDefaults = .standard

    func load(uid: String) -> PinnedChats? {
        defaults.data(forKey: Self.prefix + uid).flatMap { try? JSONDecoder().decode(PinnedChats.self, from: $0) }
    }

    func save(_ pins: PinnedChats, uid: String) {
        guard let data = try? JSONEncoder().encode(pins) else { return }
        defaults.set(data, forKey: Self.prefix + uid)
    }

    /// On sign-out.
    func removeAll() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) {
            defaults.removeObject(forKey: key)
        }
    }
}
