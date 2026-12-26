import CoreGraphics
import Foundation
import SwiftUI

/// Decides when the chat thread should scroll itself to the bottom.
///
/// Rules (from the owner):
/// - New information below the visible area while the list is at the bottom: scroll right
///   away, unless the user is touching the list.
/// - New information below the visible area while the list is NOT at the bottom: scroll right
///   away only if the user has not touched or scrolled the list for `idleGrace` (20 s).
///   Otherwise wait until 20 s after their last touch / scroll, then scroll if they are still
///   not touching. Touching or scrolling again restarts the 20 s.
/// - Keyboard use, typing and composer growth do not count as touching and never reset the timer.
///
/// Details:
/// - Older messages paged in above (history) never trigger a scroll.
/// - While the user manipulates the list, scrolls are held back and re-evaluated when they let
///   go (and the fling settles): scroll at once if they let go at the bottom, otherwise 20 s later.
/// - The keyboard or composer shrinking the visible area keeps the bottom visible when the
///   user was at the bottom.
///
/// Pure value type, no views, no clock of its own (callers pass `now`), so it can be unit tested.
struct ChatAutoScroll: Equatable {
    /// How close to the bottom (in points) counts as "at the bottom".
    static let bottomTolerance: CGFloat = 80
    /// How long after the user's last touch / scroll a scrolled-up list may be moved for them.
    static let idleGrace: TimeInterval = 20
    /// How long after our own scroll to the bottom the list may still be moved by the system.
    static let settleTime: TimeInterval = 1.5

    /// What the view should do.
    enum Action: Equatable {
        case none
        /// Scroll to the bottom now.
        case scrollNow
        /// Call `delayElapsed(now:)` at this moment (it decides whether to scroll then).
        case scrollAt(Date)
    }

    private(set) var isUserManipulating = false
    /// A message's long-press menu is open. The list stays still so the menu keeps its place.
    private(set) var isMenuOpen = false
    /// New information arrived that has not been scrolled to yet (held while touching, or waiting
    /// for the 20 s grace).
    private(set) var hasPendingScroll = false
    private(set) var distanceFromBottom: CGFloat = 0
    /// Whether the list is resting at the bottom. Only scrolling (offset-only changes) can move it
    /// away from the bottom; content or viewport size changes (new rows, keyboard) do not, so a
    /// row that just arrived below the fold does not make a list that was at the bottom count as
    /// scrolled up. The thread opens at the bottom.
    private(set) var isAtBottom = true
    /// End (or start) of the user's most recent touch / drag / fling. nil = not touched yet this session.
    private(set) var lastUserInteraction: Date?
    /// The list belongs at the bottom but isn't there yet: it is opening, or rows were just added.
    var isHeadedToBottom: Bool {
        isAtBottom && (hasPendingScroll || distanceFromBottom > Self.bottomTolerance)
    }
    /// At the bottom, with nobody touching the list and no jump on its way.
    var isRestingAtBottom: Bool {
        isAtBottom && distanceFromBottom <= Self.bottomTolerance
            && !isUserManipulating && !isMenuOpen && !jumpInFlight
    }
    /// Our own scroll to the bottom is in flight; its intermediate offsets are not the user scrolling up.
    private var programmaticScrollInFlight = false
    /// Until then, or until the user touches the list, leaving the bottom is not the user
    /// scrolling up. With a very long message just added, SwiftUI sometimes moves the list a few
    /// screens up shortly after it has come to rest at the bottom.
    private var settlesUntil: Date?
    /// Our own scroll to a quoted or found message is in flight; nothing may pull the list back down.
    private(set) var jumpInFlight = false
    private var contentHeight: CGFloat?
    private var viewportHeight: CGFloat?

    /// Call when new information appeared below the visible area (see `hasChangesBelowFold`).
    mutating func newInformationBelowFold(now: Date) -> Action {
        hasPendingScroll = true
        return evaluatePending(now: now)
    }

    /// Call whenever the scroll geometry changes.
    /// - Parameter distanceFromBottom: Content hidden below the visible area, in points (<= 0 at the bottom).
    mutating func geometryChanged(
        contentHeight: CGFloat,
        viewportHeight: CGFloat,
        distanceFromBottom: CGFloat,
        now: Date
    ) -> Action {
        let firstMeasurement = self.contentHeight == nil || self.viewportHeight == nil
        let sizeChanged = self.contentHeight.map { abs($0 - contentHeight) > 0.5 } ?? false
            || self.viewportHeight.map { abs($0 - viewportHeight) > 0.5 } ?? false
        let wasAtBottom = self.distanceFromBottom <= Self.bottomTolerance
        self.contentHeight = contentHeight
        self.viewportHeight = viewportHeight
        self.distanceFromBottom = distanceFromBottom

        // Rows laid out along the way change the content size. Where the list ends up is
        // settled in `endJump`.
        if jumpInFlight { return .none }

        let nowAtBottom = distanceFromBottom <= Self.bottomTolerance
        if nowAtBottom {
            isAtBottom = true
            programmaticScrollInFlight = false
        } else if !sizeChanged && !firstMeasurement && !programmaticScrollInFlight {
            if isAtBottom, !isUserManipulating, let settlesUntil, now < settlesUntil {
                return newInformationBelowFold(now: now)
            }
            // Offset-only change while not ours: the user scrolled away from the bottom.
            isAtBottom = false
        }

        // Offset-only changes are scrolling (the user's or ours), never a reason to scroll.
        // Size changes while at the bottom (keyboard, composer, a photo settling) keep the bottom visible.
        guard sizeChanged, wasAtBottom, distanceFromBottom > 1 else { return .none }
        return newInformationBelowFold(now: now)
    }

    /// Call when the user starts or stops touching / dragging / flinging the message list.
    /// Keyboard focus and typing must NOT be reported here, nor our own programmatic scrolls.
    mutating func setUserManipulating(_ manipulating: Bool, now: Date) -> Action {
        guard manipulating != isUserManipulating else { return .none }
        isUserManipulating = manipulating
        lastUserInteraction = now
        if manipulating {
            programmaticScrollInFlight = false
            settlesUntil = nil
            if jumpInFlight {
                jumpInFlight = false
                isAtBottom = distanceFromBottom <= Self.bottomTolerance
            }
            return .none
        }
        return evaluatePending(now: now)
    }

    /// Call when a message's long-press menu opens or closes. Scrolls wait until it closes.
    mutating func setMenuOpen(_ open: Bool, now: Date) -> Action {
        guard open != isMenuOpen else { return .none }
        isMenuOpen = open
        return evaluatePending(now: now)
    }

    /// Call when a `.scrollAt` moment has come (timers may fire late or be stale; that is fine).
    mutating func delayElapsed(now: Date) -> Action {
        evaluatePending(now: now)
    }

    /// Call right before actually scrolling to the bottom. Returns false (and keeps the scroll
    /// pending) when the user grabbed the list or opened a message's menu in the meantime.
    mutating func beginScrollToBottom(now: Date) -> Bool {
        guard !isUserManipulating, !isMenuOpen else {
            hasPendingScroll = true
            return false
        }
        hasPendingScroll = false
        isAtBottom = true
        programmaticScrollInFlight = true
        // Not extended by the scrolls it causes, so they come to an end.
        if settlesUntil.map({ now >= $0 }) ?? true { settlesUntil = now.addingTimeInterval(Self.settleTime) }
        return true
    }

    /// Call right before scrolling to a message the user picked. Counts as the user
    /// scrolling there: new messages leave them at it for the 20 s grace.
    mutating func beginJump(now: Date) {
        jumpInFlight = true
        programmaticScrollInFlight = false
        settlesUntil = nil
        hasPendingScroll = false
        isAtBottom = false
        lastUserInteraction = now
    }

    /// Call when the scroll to that message has settled.
    mutating func endJump(now: Date) -> Action {
        guard jumpInFlight else { return .none }
        jumpInFlight = false
        isAtBottom = distanceFromBottom <= Self.bottomTolerance
        return evaluatePending(now: now)
    }

    /// When the 20 s grace since the last touch / scroll ends, or nil if it already has.
    func graceEnd(now: Date) -> Date? {
        guard let lastUserInteraction else { return nil }
        let end = lastUserInteraction.addingTimeInterval(Self.idleGrace)
        return end > now ? end : nil
    }

    private mutating func evaluatePending(now: Date) -> Action {
        guard hasPendingScroll, !isUserManipulating, !isMenuOpen else { return .none }
        if isAtBottom { return .scrollNow }
        if let end = graceEnd(now: now) { return .scrollAt(end) }
        return .scrollNow
    }

    // MARK: - Pure helpers

    /// Rows that are new or whose content changed, ignoring rows paged in above the
    /// previously first row (older history) and rows that were removed.
    static func changedIds<Row: Identifiable & Equatable>(old: [Row], new: [Row]) -> [Row.ID] {
        let oldById = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let start = old.first.flatMap { first in new.firstIndex { $0.id == first.id } } ?? new.startIndex
        return new[start...].filter { oldById[$0.id] != $0 }.map(\.id)
    }

    /// Whether rows were added above the previously first row (older history).
    static func hasOlderRowsAdded<Row: Identifiable>(old: [Row], new: [Row]) -> Bool {
        guard let first = old.first, let newFirst = new.first, first.id != newFirst.id else { return false }
        return new.contains { $0.id == first.id }
    }

    /// The rows that are really laid out while the list rests at the bottom: from the last one
    /// up, each right above the next. A lazy list can leave the frame of a row it dropped behind,
    /// from when that row was on screen.
    /// - Parameter orderedIds: All rows top to bottom.
    static func framesUpFromBottom(orderedIds: [String], rowFrames: [String: CGRect]) -> [String: CGRect] {
        var result: [String: CGRect] = [:]
        var top = CGFloat.infinity
        for id in orderedIds.reversed() {
            guard let frame = rowFrames[id], frame.maxY <= top + 1 else { break }
            result[id] = frame
            top = frame.minY
        }
        return result
    }

    /// Which row to hold still while rows are added above, and the scroll anchor that keeps it
    /// where it is: that point of the row lines up with the same point of the visible area.
    /// - Parameter rowFrames: Laid-out rows, relative to the top of the visible area.
    static func placeToKeep(rowFrames: [String: CGRect], viewportHeight: CGFloat) -> (id: String, anchor: UnitPoint)? {
        let visible = rowFrames.filter { $0.value.maxY > 0 && $0.value.minY < viewportHeight }
        let whole = visible.filter { $0.value.minY >= 0 && $0.value.maxY <= viewportHeight }
        guard let (id, frame) = (whole.isEmpty ? visible : whole).min(by: { $0.value.minY < $1.value.minY }) else {
            return nil
        }
        // A row exactly as tall as the visible area lines up the same way at any point.
        let room = viewportHeight - frame.height
        return (id, UnitPoint(x: 0.5, y: abs(room) < 0.5 ? 0 : frame.minY / room))
    }

    /// Whether to load the page before the first row: the user scrolled up and is getting
    /// close to the top, or the loaded rows don't fill the screen.
    /// - Parameter contentMinY: Top of the content relative to the top of the visible area.
    func shouldLoadOlder(contentMinY: CGFloat) -> Bool {
        guard let contentHeight, let viewportHeight, viewportHeight > 0 else { return false }
        if contentHeight <= viewportHeight { return true }
        return !isAtBottom && -contentMinY < viewportHeight * 2
    }

    /// Whether any changed row is at least partly below the visible area.
    /// - Parameters:
    ///   - orderedIds: All rows top to bottom.
    ///   - rowBelowFold: For rows currently laid out (lazy list): true when part of the row
    ///     is hidden below the visible area. Rows not laid out are treated as below the fold
    ///     when they come after every laid-out row or after one that is below it (very long
    ///     messages are always laid out), otherwise as above it.
    static func hasChangesBelowFold(
        changedIds: [String],
        orderedIds: [String],
        rowBelowFold: [String: Bool]
    ) -> Bool {
        guard !changedIds.isEmpty else { return false }
        var indexById: [String: Int] = [:]
        for (index, id) in orderedIds.enumerated() { indexById[id] = index }
        let lastLaidOut = rowBelowFold.keys.compactMap { indexById[$0] }.max()
        let firstBelow = rowBelowFold.filter(\.value).keys.compactMap { indexById[$0] }.min()
        for id in changedIds {
            if let below = rowBelowFold[id] {
                if below { return true }
                continue
            }
            guard let index = indexById[id] else { continue }
            if lastLaidOut.map({ index > $0 }) ?? true { return true }
            if let firstBelow, index > firstBelow { return true }
        }
        return false
    }
}
