import CoreGraphics

/// Decides when the chat thread should scroll itself to the bottom.
///
/// Model: the thread is "pinned" to the bottom while the user is at or near the bottom.
/// Only the user scrolling away (while touching, dragging or flinging the list) unpins it.
/// Content growing (new messages, reactions, photos loading) or the viewport shrinking
/// (keyboard, taller composer, typing indicator) never unpins it. Instead, while pinned,
/// those changes ask for a scroll so the newest content stays visible.
///
/// While the user is manipulating the list, scrolls are held back and run once they let go,
/// as long as they ended up at or near the bottom.
///
/// Pure value type, no SwiftUI, so it can be unit tested.
struct ChatAutoScroll: Equatable {
    /// How close to the bottom (in points) still counts as "at the bottom".
    static let defaultThreshold: CGFloat = 80

    let threshold: CGFloat
    private(set) var isPinnedToBottom = true
    private(set) var isUserManipulating = false
    /// Something changed while the user was manipulating the list; scroll when they let go.
    private(set) var hasPendingScroll = false
    /// A new message arrived while the user was scrolled up reading older messages.
    private(set) var hasUnseenNewMessages = false
    private(set) var distanceFromBottom: CGFloat = 0
    private var contentHeight: CGFloat?
    private var viewportHeight: CGFloat?

    init(threshold: CGFloat = ChatAutoScroll.defaultThreshold) {
        self.threshold = threshold
    }

    var isNearBottom: Bool { distanceFromBottom <= threshold }

    /// Show a "jump to latest" control: user is scrolled up and new messages arrived below.
    var showsJumpToLatest: Bool { !isPinnedToBottom && hasUnseenNewMessages }

    /// Call whenever the scroll geometry changes.
    /// - Parameters:
    ///   - contentHeight: Full height of the scrollable content.
    ///   - viewportHeight: Visible height of the scroll view.
    ///   - distanceFromBottom: Content below the visible area, in points (<= 0 at the bottom).
    /// - Returns: true when the view should scroll to the bottom now.
    mutating func geometryChanged(contentHeight: CGFloat, viewportHeight: CGFloat, distanceFromBottom: CGFloat) -> Bool {
        let sizeChanged = self.contentHeight.map { abs($0 - contentHeight) > 0.5 } ?? false
            || self.viewportHeight.map { abs($0 - viewportHeight) > 0.5 } ?? false
        self.contentHeight = contentHeight
        self.viewportHeight = viewportHeight
        self.distanceFromBottom = distanceFromBottom

        if isNearBottom {
            pin()
        } else if isUserManipulating && !sizeChanged {
            // The user dragged / flung the list away from the bottom: they want to read history.
            isPinnedToBottom = false
        }

        // Content grew below the fold or the viewport shrank (keyboard, composer) while pinned.
        // Even a few points hidden below the fold (e.g. a new reaction row) is worth a scroll.
        guard sizeChanged, isPinnedToBottom, distanceFromBottom > 1 else { return false }
        return requestScroll()
    }

    /// Call when the data shown changes (new message, reaction, status, upload progress...).
    /// - Parameter isNewMessage: true when a new message was added at the bottom.
    /// - Returns: true when the view should scroll to the bottom now.
    mutating func contentChanged(isNewMessage: Bool = false) -> Bool {
        guard isPinnedToBottom else {
            if isNewMessage { hasUnseenNewMessages = true }
            return false
        }
        return requestScroll()
    }

    /// Call when the user starts or stops touching / dragging / flinging the message list.
    /// Keyboard focus and typing must NOT be reported here.
    /// - Returns: true when the view should scroll to the bottom now (a held-back scroll).
    mutating func setUserManipulating(_ manipulating: Bool) -> Bool {
        guard manipulating != isUserManipulating else { return false }
        isUserManipulating = manipulating
        guard !manipulating else { return false }
        let pending = hasPendingScroll
        hasPendingScroll = false
        if isNearBottom { pin() }
        return isPinnedToBottom && (pending || distanceFromBottom > 1)
    }

    /// The user explicitly asked to go to the latest messages (e.g. tapped "jump to latest").
    mutating func jumpToLatest() {
        pin()
        hasPendingScroll = false
    }

    private mutating func pin() {
        isPinnedToBottom = true
        hasUnseenNewMessages = false
    }

    private mutating func requestScroll() -> Bool {
        if isUserManipulating {
            hasPendingScroll = true
            return false
        }
        return true
    }
}
