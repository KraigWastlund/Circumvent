import Foundation

/// A reply typed into a notification, kept on this device until the server has it.
struct NotificationReply: Codable, Equatable {
    enum State: String, Codable {
        /// Handed to Firestore, which sends it once there is a connection.
        case sending
        /// Refused. The chat puts the text in its message box.
        case failed
    }

    /// Also the ID of the message it becomes.
    var id: String
    var chatId: String
    var uid: String
    var text: String
    var state: State = .sending
}

/// What the person is told when a reply didn't go out right away.
enum NotificationReplyNotice: Equatable {
    /// No connection: Firestore still has it and sends it later.
    case waiting
    case failed
    /// Signed out, so there is no chat to keep it in. The notice is the only copy.
    case unavailable

    var title: String {
        self == .waiting ? "Reply not sent yet" : "Reply not sent"
    }

    func body(text: String) -> String {
        switch self {
        case .waiting: return "“\(text)”\nIt will send when you open Yak Yak with an internet connection."
        case .failed: return "“\(text)”\nOpen the chat to try again."
        case .unavailable: return "“\(text)”\nOpen Yak Yak and try again."
        }
    }
}

struct NotificationReplyStore {
    private static let key = "circumvent.notificationReplies"
    var defaults: UserDefaults = .standard

    var all: [NotificationReply] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([NotificationReply].self, from: data)) ?? []
    }

    func save(_ reply: NotificationReply) {
        var replies = all
        if let index = replies.firstIndex(where: { $0.id == reply.id }) {
            replies[index] = reply
        } else {
            replies.append(reply)
        }
        write(replies)
    }

    func remove(ids: Set<String>) {
        write(all.filter { !ids.contains($0.id) })
    }

    func removeAll() {
        defaults.removeObject(forKey: Self.key)
    }

    private func write(_ replies: [NotificationReply]) {
        guard !replies.isEmpty else { return removeAll() }
        defaults.set(try? JSONEncoder().encode(replies), forKey: Self.key)
    }
}
