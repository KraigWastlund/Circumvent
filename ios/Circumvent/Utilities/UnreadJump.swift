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
    /// When `newestUnreadId` of the spot was sent.
    private var newestUnreadAt: Date?
    /// The server has confirmed the loaded messages since the user came back. Until then what
    /// they missed may not have arrived.
    private var isConfirmed = false
    /// It was decided where the spot is in the thread, now that the thread is at rest.
    private(set) var isPlaced = false

    /// What was read before this visit, while the visit hasn't got as far as showing what was
    /// missed. The thread is marked read long before that, so a thread that is built again in
    /// the meantime can't get this from the chat.
    var unfinishedReadAt: Date? {
        isConfirmed && (isPlaced || !isWaiting) ? nil : readUpTo
    }

    /// What was read before this visit, or the newest missed message if they have been to the spot.
    private var readUpTo: Date? {
        guard let window else { return nil }
        guard !isWaiting, let newestUnreadAt else { return window.readAt }
        return max(window.readAt, newestUnreadAt)
    }

    /// There is a spot the user hasn't been to yet.
    var isWaiting: Bool { spot != nil && spot?.newestUnreadId != visitedUpTo }

    /// The message to put the divider above.
    var dividerId: String? { spot.flatMap { $0.isLoaded ? $0.firstUnreadId : nil } }

    /// Call when the thread comes on screen, before marking it read.
    /// - Parameter readAt: When the user last read the chat; nil if never, which leaves no spot.
    mutating func cameBack(readAt: Date?, now: Date) {
        // Just a look at Control Center, say, doesn't take away a spot they still want to go to.
        guard let readAt, !isWaiting else { return }
        // The last visit marked the chat read, but what was missed hadn't arrived yet. The app
        // can become active twice in a row, for example when it is opened from a notification.
        let unfinished = isConfirmed ? nil : readUpTo
        window = Window(readAt: min(readAt, unfinished ?? readAt), cameBackAt: now)
        isConfirmed = false
        isPlaced = false
    }

    /// Call when messages load or change. An earlier spot stays until there is a new one.
    /// - Parameters:
    ///   - messages: The loaded part of the chat, oldest first.
    ///   - isConfirmed: These just came from the server, not from the local copy.
    mutating func messagesChanged(
        _ messages: [Message], hasOlder: Bool, currentUid: String, isConfirmed: Bool = true
    ) {
        guard let window else { return }
        if isConfirmed { self.isConfirmed = true }
        let missed = messages.prefix { $0.createdAt <= window.cameBackAt }
        // Whoever wrote something, on another device say, had read what was above it.
        let lastRead = missed.lastIndex { $0.createdAt <= window.readAt || $0.senderId == currentUid }
        let unread = missed[(lastRead.map { $0 + 1 } ?? missed.startIndex)...]
        // "Kraig added Logan" doesn't make a chat unread.
        guard let first = unread.firstIndex(where: { !$0.isSystem }),
              let newest = unread.lastIndex(where: { !$0.isSystem }) else { return }
        newestUnreadAt = messages[newest].createdAt
        spot = Spot(
            lastReadId: first > messages.startIndex ? messages[first - 1].id : nil,
            firstUnreadId: messages[first].id,
            newestUnreadId: messages[newest].id,
            isLoaded: lastRead != nil || !hasOlder
        )
    }

    /// Call when the thread is at rest and `position` was known.
    mutating func placed() {
        isPlaced = true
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
