import Foundation

/// What the chat's photo album shows.
enum ChatAlbum: Equatable {
    case loading
    /// Newest first. Empty when the chat has no photos or videos.
    case loaded([Message])
    /// Nothing saved on this phone and the server hasn't answered yet.
    case waitingForServer
    case failed

    /// `isFromCache`: the server hasn't confirmed `messages` yet, so an empty list doesn't
    /// mean the chat has no photos.
    init(messages: [Message], isFromCache: Bool) {
        let items = Self.items(from: messages)
        self = items.isEmpty && isFromCache ? .waitingForServer : .loaded(items)
    }

    /// Photos and videos that can be opened, newest first. Deleted ones are left out.
    static func items(from messages: [Message]) -> [Message] {
        messages
            .filter { $0.isMedia && !($0.mediaPath ?? "").isEmpty }
            .sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }
}
