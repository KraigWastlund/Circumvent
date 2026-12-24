import Foundation

/// A list everyone in a chat shares, such as groceries (`chats/{chatId}/lists/{listId}`).
struct SharedList: Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var title: String
    var createdAt: Date

    /// The Firestore rules allow no more than this.
    static let maximumTitleLength = 80

    init(id: String, title: String, createdAt: Date) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
    }

    init?(id: String, data: [String: Any]) {
        guard let title = data["title"] as? String,
              let createdAt = FirestoreMapper.date(from: data["createdAt"]) else { return nil }
        self.init(id: id, title: title, createdAt: createdAt)
    }

    static func newestFirst(_ lists: [SharedList]) -> [SharedList] {
        lists.sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    /// Text as it is saved: trimmed and cut to `limit`, or nil when nothing is left. Counts
    /// UTF-16 units, which is never fewer than the rules count.
    static func entry(_ raw: String, limit: Int) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.utf16.count > limit { text.removeLast() }
        return text.isEmpty ? nil : text
    }
}

/// What it takes to open a shared list from the thread line about it.
struct SharedListLink: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var title: String

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    /// From a `.listChange` message. Nil when it doesn't name a list, as when that was deleted.
    init?(message data: [String: Any]) {
        guard let id = data["listId"] as? String, !id.isEmpty else { return nil }
        self.init(id: id, title: data["listTitle"] as? String ?? "List")
    }
}

/// One line of a shared list (`chats/{chatId}/lists/{listId}/items/{itemId}`).
struct SharedListItem: Identifiable, Equatable, Sendable {
    var id: String
    var text: String
    var createdAt: Date
    var isDone = false
    /// Who checked it off, and when. Nil while it isn't checked.
    var doneBy: String?
    var doneAt: Date?

    /// The Firestore rules allow no more than this.
    static let maximumTextLength = 500

    init(id: String, text: String, createdAt: Date, isDone: Bool = false, doneBy: String? = nil, doneAt: Date? = nil) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.isDone = isDone
        self.doneBy = doneBy
        self.doneAt = doneAt
    }

    init?(id: String, data: [String: Any]) {
        guard let text = data["text"] as? String,
              let createdAt = FirestoreMapper.date(from: data["createdAt"]) else { return nil }
        self.init(
            id: id,
            text: text,
            createdAt: createdAt,
            isDone: data["done"] as? Bool ?? false,
            doneBy: data["doneBy"] as? String,
            doneAt: FirestoreMapper.date(from: data["doneAt"])
        )
    }

    /// What is left to do, newest first so an added item shows up right under the text field,
    /// then what is checked off, latest first.
    static func displayOrder(_ items: [SharedListItem]) -> [SharedListItem] {
        items.sorted { a, b in
            if a.isDone != b.isDone { return !a.isDone }
            let (first, second) = (a.sortDate, b.sortDate)
            return (first, a.id) > (second, b.id)
        }
    }

    private var sortDate: Date { isDone ? doneAt ?? createdAt : createdAt }
}

/// What a screen of shared lists, or of one list's items, shows.
enum SharedListContent<Element: Equatable>: Equatable {
    case loading
    case loaded([Element])
    /// Nothing saved on this phone and the server hasn't answered yet.
    case waitingForServer
    case failed

    /// `isFromCache`: the server hasn't confirmed `elements` yet, so empty may not be empty.
    init(_ elements: [Element], isFromCache: Bool) {
        self = elements.isEmpty && isFromCache ? .waitingForServer : .loaded(elements)
    }
}
