import CoreGraphics

/// Decides when the chat thread should scroll itself to the bottom.
///
/// Rule (from the owner): whenever new information appears below the visible area,
/// scroll down to it, unless the user is touching, dragging or flinging the message list
/// right now. Keyboard use does not count as manipulating the list.
///
/// - New / changed rows below the fold scroll to the bottom, wherever the user had scrolled to.
/// - Older messages paged in above (history) never trigger a scroll.
/// - While the user manipulates the list, scrolls are held back and run once they let go
///   and the fling settles, regardless of where they ended up.
/// - The keyboard or composer shrinking the visible area keeps the bottom visible when the
///   user was at the bottom.
///
/// Pure value type, no SwiftUI, so it can be unit tested.
struct ChatAutoScroll: Equatable {
    /// How close to the bottom (in points) counts as "at the bottom" for layout-only changes
    /// (keyboard, composer growth, content settling) that carry no new information by themselves.
    static let bottomTolerance: CGFloat = 80

    private(set) var isUserManipulating = false
    /// New information arrived while the user was manipulating the list; scroll when they let go.
    private(set) var hasPendingScroll = false
    private(set) var distanceFromBottom: CGFloat = 0
    private var contentHeight: CGFloat?
    private var viewportHeight: CGFloat?

    /// Call when new information appeared below the visible area
    /// (see `hasChangesBelowFold`). Returns true when the view should scroll to the bottom now.
    mutating func newInformationBelowFold() -> Bool {
        if isUserManipulating {
            hasPendingScroll = true
            return false
        }
        return true
    }

    /// Call whenever the scroll geometry changes.
    /// - Parameter distanceFromBottom: Content hidden below the visible area, in points (<= 0 at the bottom).
    /// - Returns: true when the view should scroll to the bottom now.
    mutating func geometryChanged(contentHeight: CGFloat, viewportHeight: CGFloat, distanceFromBottom: CGFloat) -> Bool {
        let sizeChanged = self.contentHeight.map { abs($0 - contentHeight) > 0.5 } ?? false
            || self.viewportHeight.map { abs($0 - viewportHeight) > 0.5 } ?? false
        let wasAtBottom = self.distanceFromBottom <= Self.bottomTolerance
        self.contentHeight = contentHeight
        self.viewportHeight = viewportHeight
        self.distanceFromBottom = distanceFromBottom
        // Offset-only changes are scrolling (the user's or ours), never a reason to scroll.
        guard sizeChanged, wasAtBottom, distanceFromBottom > 1 else { return false }
        return newInformationBelowFold()
    }

    /// Call when the user starts or stops touching / dragging / flinging the message list.
    /// Keyboard focus and typing must NOT be reported here.
    /// - Returns: true when a held-back scroll should run now.
    mutating func setUserManipulating(_ manipulating: Bool) -> Bool {
        guard manipulating != isUserManipulating else { return false }
        isUserManipulating = manipulating
        guard !manipulating else { return false }
        defer { hasPendingScroll = false }
        return hasPendingScroll
    }

    // MARK: - Pure helpers

    /// Rows that are new or whose content changed, ignoring rows paged in above the
    /// previously first row (older history) and rows that were removed.
    static func changedIds<Row: Identifiable & Equatable>(old: [Row], new: [Row]) -> [Row.ID] {
        let oldById = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let start = old.first.flatMap { first in new.firstIndex { $0.id == first.id } } ?? new.startIndex
        return new[start...].filter { oldById[$0.id] != $0 }.map(\.id)
    }

    /// Whether any changed row is at least partly below the visible area.
    /// - Parameters:
    ///   - orderedIds: All rows top to bottom.
    ///   - rowBelowFold: For rows currently laid out (lazy list): true when part of the row
    ///     is hidden below the visible area. Rows not laid out are treated as below the fold
    ///     when they come after every laid-out row, otherwise as above it.
    static func hasChangesBelowFold(
        changedIds: [String],
        orderedIds: [String],
        rowBelowFold: [String: Bool]
    ) -> Bool {
        guard !changedIds.isEmpty else { return false }
        var indexById: [String: Int] = [:]
        for (index, id) in orderedIds.enumerated() { indexById[id] = index }
        let lastLaidOut = rowBelowFold.keys.compactMap { indexById[$0] }.max()
        for id in changedIds {
            if let below = rowBelowFold[id] {
                if below { return true }
                continue
            }
            guard let index = indexById[id] else { continue }
            if lastLaidOut.map({ index > $0 }) ?? true { return true }
        }
        return false
    }
}
