import CoreGraphics
import Foundation

/// Where the user left off in a thread, for the "Unread" divider and the button that jumps there.
///
/// Opening the thread and coming back to the app both count as coming back (`cameBack`). What was
/// already read is taken at that moment, because the thread is marked read right after. Messages
/// that arrive while the thread is on screen are not something to jump back to.
///
/// Pure value type, no views, no clock of its own, so it can be unit tested.
struct UnreadJump: Equatable {
    /// The place between the last read message and the first unread one.
    struct Spot: Equatable {
        /// The message right above the first unread one, or nil when none is loaded.
        var lastReadId: String?
        var firstUnreadId: String
        var newestUnreadId: String
        /// False while the last read message is further back than the loaded part of the chat.
        /// `firstUnreadId` is then only the oldest one loaded.
        var isLoaded: Bool
    }

    enum Position: Equatable {
        case above, onScreen, below
        /// Nothing is laid out yet.
        case unknown
    }

    private struct Window: Equatable {
        var readAt: Date
        var cameBackAt: Date
    }

    private var window: Window?
    private(set) var spot: Spot?
    /// `newestUnreadId` of the spot when the user saw it. More missed messages can still load
    /// after that and push it off screen again.
    private var visitedUpTo: String?

    /// There is a spot the user hasn't been to yet.
    var isWaiting: Bool { spot != nil && spot?.newestUnreadId != visitedUpTo }

    /// The message to put the divider above.
    var dividerId: String? { spot.flatMap { $0.isLoaded ? $0.firstUnreadId : nil } }

    /// Call when the thread comes on screen, before marking it read.
    /// - Parameter readAt: When the user last read the chat; nil if never, which leaves no spot.
    mutating func cameBack(readAt: Date?, now: Date) {
        // Just a look at Control Center, say, doesn't take away a spot they still want to go to.
        guard let readAt, !isWaiting else { return }
        window = Window(readAt: readAt, cameBackAt: now)
    }

    /// Call when messages load or change. An earlier spot stays until there is a new one.
    /// - Parameter messages: The loaded part of the chat, oldest first.
    mutating func messagesChanged(_ messages: [Message], hasOlder: Bool, currentUid: String) {
        guard let window else { return }
        let missed = messages.prefix { $0.createdAt <= window.cameBackAt }
        // Whoever wrote something, on another device say, had read what was above it.
        let lastRead = missed.lastIndex { $0.createdAt <= window.readAt || $0.senderId == currentUid }
        let unread = missed[(lastRead.map { $0 + 1 } ?? missed.startIndex)...]
        // "Kraig added Logan" doesn't make a chat unread.
        guard let first = unread.firstIndex(where: { !$0.isSystem }),
              let newest = unread.last(where: { !$0.isSystem }) else { return }
        spot = Spot(
            lastReadId: first > messages.startIndex ? messages[first - 1].id : nil,
            firstUnreadId: messages[first].id,
            newestUnreadId: newest.id,
            isLoaded: lastRead != nil || !hasOlder
        )
    }

    /// Call when the spot was on screen.
    mutating func visited() {
        visitedUpTo = spot?.newestUnreadId
    }

    /// Whether the last read message, or the start of the first unread one, is on screen.
    /// - Parameter rowFrames: Laid-out rows, relative to the top of the visible area.
    func isOnScreen(rowFrames: [String: CGRect], viewportHeight: CGFloat) -> Bool {
        guard let spot, spot.isLoaded else { return false }
        if let frame = spot.lastReadId.flatMap({ rowFrames[$0] }), frame.maxY > 1, frame.minY < viewportHeight - 1 {
            return true
        }
        guard let top = rowFrames[spot.firstUnreadId]?.minY else { return false }
        return top >= -1 && top < viewportHeight - 1
    }

    /// Where the spot is compared to the visible part of the thread.
    /// - Parameter orderedIds: All loaded messages, oldest first.
    func position(orderedIds: [String], rowFrames: [String: CGRect], viewportHeight: CGFloat) -> Position {
        guard let spot, viewportHeight > 0 else { return .unknown }
        if isOnScreen(rowFrames: rowFrames, viewportHeight: viewportHeight) { return .onScreen }
        let visible = Set(rowFrames.filter { $0.value.maxY > 0 && $0.value.minY < viewportHeight }.keys)
        guard let firstVisible = orderedIds.firstIndex(where: visible.contains) else { return .unknown }
        guard spot.isLoaded else { return .above }
        guard let index = orderedIds.firstIndex(of: spot.firstUnreadId) else { return .unknown }
        // Equal: the first unread message is so tall that its start is off screen.
        return index <= firstVisible ? .above : .below
    }
}
