import Foundation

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
