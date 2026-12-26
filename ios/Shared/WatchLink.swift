import Foundation

/// What the iPhone app and the Apple Watch app say to each other over WatchConnectivity.
///
/// The watch never signs in and never talks to the server: it asks the iPhone, which reads and
/// sends with its own sign-in and message keys.
enum WatchLink {
    /// The only key in the dictionaries WatchConnectivity carries; the value is JSON.
    private static let key = "payload"

    static let maxChats = 25
    static let maxMessages = 25
    static let maxTextLength = 1500
    static let maxPreviewLength = 120
    /// WatchConnectivity refuses messages over 65 KB.
    static let maxPayloadBytes = 55_000

    static func encode<Value: Encodable>(_ value: Value) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(value) else { return [:] }
        return [key: data]
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from dictionary: [String: Any]) -> Value? {
        guard let data = dictionary[key] as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func shortened(_ text: String, to length: Int) -> String {
        text.count > length ? text.prefix(length - 1) + "…" : text
    }

    /// In the form Firestore uses. Made on the watch, so a message that reaches the iPhone twice
    /// is sent once.
    static func newMessageId() -> String {
        let characters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
        return String((0..<20).compactMap { _ in characters.randomElement() })
    }
}

// MARK: - What the watch shows

struct WatchChat: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var title: String
    var preview: String
    var date: Date
    var isUnread: Bool
    var isMuted: Bool
    var isGroup: Bool
    var initials: String
    var colorHex: String
}

/// The chat list, sent whenever it changes.
struct WatchSnapshot: Codable, Equatable {
    /// Who is signed in on the iPhone; nil for nobody.
    var uid: String?
    var chats: [WatchChat] = []
    /// The same number as the app icon's badge.
    var unreadCount = 0
    /// Emoji offered as reactions, most used first.
    var reactions: [String] = []
    /// Snapshots can arrive out of order; the newest one counts.
    var madeAt: Date

    func hasSameContent(as other: WatchSnapshot) -> Bool {
        var other = other
        other.madeAt = madeAt
        return self == other
    }
}

struct WatchReaction: Codable, Equatable, Identifiable {
    var id: String { emoji }
    var emoji: String
    var count: Int
    var isMine: Bool
}

struct WatchMessage: Codable, Equatable, Identifiable {
    enum Status: String, Codable {
        /// On its way, from the watch or the iPhone.
        case sending
        /// The iPhone isn't nearby; goes out once it is.
        case queued
        case failed
    }

    var id: String
    /// Only for other people's messages in a group.
    var senderName: String?
    var isMine: Bool
    /// A line such as "Kraig added Logan".
    var isSystem = false
    /// False for messages that can't get reactions.
    var canReact = true
    var text: String
    var date: Date
    /// Has a picture to ask for with `WatchRequest.image`.
    var hasImage = false
    var reactions: [WatchReaction] = []
    var status: Status?
}

struct WatchThread: Codable, Equatable {
    var chatId: String
    /// Oldest first.
    var messages: [WatchMessage]
    var madeAt: Date

    /// Without the oldest messages, when all of them together are too much for one transfer.
    func fitted(maxBytes: Int = WatchLink.maxPayloadBytes) -> WatchThread {
        var thread = self
        while thread.messages.count > 1,
              let size = try? JSONEncoder().encode(thread).count, size > maxBytes {
            thread.messages.removeFirst(max(1, thread.messages.count / 5))
        }
        return thread
    }
}

// MARK: - Watch to iPhone

struct WatchOutgoing: Codable, Equatable, Identifiable {
    /// Becomes the message's ID.
    var id: String
    /// Who was signed in when it was written. The iPhone refuses it for anyone else.
    var uid: String
    var chatId: String
    var text: String
    var date: Date
}

struct WatchReactionChange: Codable, Equatable {
    var uid: String
    var chatId: String
    var messageId: String
    /// nil takes the reaction back.
    var emoji: String?
}

enum WatchRequest: Codable, Equatable {
    case snapshot
    /// Asked for again every now and then while the chat is on screen. Marks it read, and has the
    /// iPhone send changes for a while.
    case thread(chatId: String)
    case image(chatId: String, messageId: String)
    case send(WatchOutgoing)
    case react(WatchReactionChange)
}

// MARK: - iPhone to watch

enum WatchSendResult: String, Codable {
    case sent
    /// The iPhone has it, but no internet connection.
    case waiting
    case failed
}

/// An answer to a request, or something the iPhone sends by itself.
enum WatchResponse: Codable, Equatable {
    case snapshot(WatchSnapshot)
    case thread(WatchThread)
    /// A small JPEG; nil when it couldn't be loaded.
    case image(Data?)
    case sent(messageId: String, WatchSendResult)
    case reacted(Bool)
    /// For the complication.
    case unread(count: Int, madeAt: Date)
    /// The chat, or without one the chat list, couldn't be loaded.
    case unavailable(chatId: String?)
}
