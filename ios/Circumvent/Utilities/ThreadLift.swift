import Observation
import SwiftUI

/// The messages of a chat pushed up past the newest one, to look at the background.
///
/// The empty space that takes only exists while it is used. It opens when a finger that came down
/// with the list resting at the bottom swipes on, and is gone once the messages are back. So
/// opening a chat, new messages and jumps can't end in it, and a swipe down from older messages
/// stops at the newest one as always. Nothing else counts it as part of the list.
@Observable
final class ThreadLift {
    /// A bit of extra swipe at the bottom leaves no gap: the messages go back by themselves.
    static let minLift: CGFloat = 56
    /// More than the typing line or a growing message box take away from the list.
    static let keyboardHeight: CGFloat = 140
    /// This much of the last row, which is empty, stays on screen when the messages are off the
    /// top. Without any row there the lazy stack guesses all heights anew and loses its place.
    static let edge: CGFloat = 2
    private static let tolerance: CGFloat = 4

    /// Height of the empty space below the newest message.
    private(set) var space: CGFloat = 0

    /// How far the messages are above their normal place. Negative when scrolled up to older ones.
    @ObservationIgnored private(set) var lift: CGFloat = 0
    @ObservationIgnored private var viewportHeight: CGFloat = 0
    /// Covered by the navigation bar, where messages still show through.
    @ObservationIgnored private var topInset: CGFloat = 0
    @ObservationIgnored private var isManipulating = false
    @ObservationIgnored private var mayOpen = false
    /// The tallest the list was since the messages were pushed up.
    @ObservationIgnored private var tallestViewport: CGFloat = 0
    @ObservationIgnored private var newestId: String?
    @ObservationIgnored private var closeTask: Task<Void, Never>?

    var isOpen: Bool { space > 0 }
    /// Pushed up right now, not just overscrolled.
    var isLifted: Bool { isOpen && lift > 0.5 }

    /// A finger starts to scroll the list.
    func dragBegan() {
        isManipulating = true
        // A chat that doesn't fill the screen is always at the bottom.
        mayOpen = isOpen || (viewportHeight > 0 && lift >= -Self.tolerance)
    }

    /// The finger is off and the list has come to rest.
    /// - Returns: Whether to scroll back to the bottom.
    func dragEnded() -> Bool {
        isManipulating = false
        mayOpen = false
        closeWhenUnused()
        return isLifted && (lift < Self.minLift || keyboardOpened())
    }

    /// The list moved or changed size.
    /// - Parameter content: The messages without the empty space, relative to the visible area.
    /// - Parameter belowRows: What `content` has below its last row.
    /// - Returns: Whether to scroll back to the bottom.
    func moved(content: CGRect, viewportHeight: CGFloat, topInset: CGFloat, belowRows: CGFloat) -> Bool {
        self.viewportHeight = viewportHeight
        self.topInset = topInset
        // A chat that doesn't fill the screen rests at the top of it.
        lift = min(viewportHeight, content.height) - content.maxY
        if isManipulating, lift < -ChatAutoScroll.bottomTolerance {
            // On to older messages. The way back ends at the newest one.
            mayOpen = false
            close()
            return false
        }
        if !isOpen {
            guard isManipulating, mayOpen, lift > 0 else { return false }
            tallestViewport = viewportHeight
        }
        tallestViewport = max(tallestViewport, viewportHeight)
        // Enough for all messages to leave the screen. Not less for the keyboard, which would
        // move them.
        let needed = max(space, viewportHeight + topInset - belowRows - Self.edge)
        if needed != space { space = needed }
        closeWhenUnused()
        return !isManipulating && isLifted && keyboardOpened()
    }

    /// - Parameter id: The newest message, or media still being sent.
    /// - Returns: Whether it is new and may have landed in the empty space, in full view.
    func newestChanged(to id: String?) -> Bool {
        defer { newestId = id }
        return isLifted && id != nil && id != newestId
    }

    /// True once for each time the list got that much shorter.
    private func keyboardOpened() -> Bool {
        guard viewportHeight < tallestViewport - Self.keyboardHeight else { return false }
        tallestViewport = viewportHeight
        return true
    }

    /// Waits a moment, because the list can report the end of an animated scroll at its start.
    private func closeWhenUnused() {
        closeTask?.cancel()
        closeTask = nil
        guard isOpen, !isManipulating, !isLifted else { return }
        closeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, !self.isManipulating, !self.isLifted else { return }
            self.close()
        }
    }

    private func close() {
        closeTask?.cancel()
        closeTask = nil
        if space != 0 { space = 0 }
    }
}

/// Puts the empty space below the messages. A view of its own, so the thread isn't redrawn for it.
struct ThreadLiftSpace: ViewModifier {
    let lift: ThreadLift

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            Color.clear
                .frame(height: lift.space)
                .accessibilityHidden(true)
        }
    }
}
