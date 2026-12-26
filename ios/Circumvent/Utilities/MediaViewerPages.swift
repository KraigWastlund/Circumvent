import Foundation

/// One page of the full-screen viewer.
struct MediaViewerItem: Identifiable, Equatable {
    /// The message's id.
    let id: String
    let target: MediaViewerTarget

    init(id: String, target: MediaViewerTarget) {
        self.id = id
        self.target = target
    }

    init?(message: Message) {
        guard let target = MediaViewerTarget(message: message) else { return nil }
        self.init(id: message.id, target: target)
    }
}

/// Swiping through a chat's photos and videos in the full-screen viewer.
enum MediaViewerPages {
    /// Everything the viewer can show, oldest first.
    /// - Parameters:
    ///   - thread: The messages loaded in the chat. They win over `album`, which can be older.
    ///   - album: All photos and videos of the chat, once they are loaded.
    static func items(thread: [Message], album: [Message] = []) -> [MediaViewerItem] {
        var newest: [String: Message] = [:]
        for message in album + thread { newest[message.id] = message }
        return ChatAlbum.items(from: Array(newest.values)).reversed().compactMap(MediaViewerItem.init)
    }

    static func positionLabel(index: Int, count: Int) -> String {
        "\(index + 1) of \(count)"
    }
}
