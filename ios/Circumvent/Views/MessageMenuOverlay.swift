import SwiftUI

/// Where the long-press menu goes. Pure geometry, so it can be unit tested.
enum MessageMenuPlacement {
    /// Kept free between the menu and the edges of the screen.
    static let margin: CGFloat = 12
    /// Between the message and the menu.
    static let gap: CGFloat = 10

    /// Top-left corner of the menu: below the message if it fits there, else above it, else
    /// over the message's end that has more room next to it. Always inside `container` as long
    /// as the menu is no larger than `maxMenuSize(in:)`.
    /// - Parameters:
    ///   - message: The visible part of the message; nil centers the menu.
    ///   - alignsTrailing: Line up with the message's right edge (own bubbles) or its left.
    static func origin(
        menu: CGSize,
        message: CGRect?,
        container: CGSize,
        alignsTrailing: Bool
    ) -> CGPoint {
        let maxX = max(margin, container.width - margin - menu.width)
        let maxY = max(margin, container.height - margin - menu.height)
        guard let message else {
            return CGPoint(
                x: max(margin, (container.width - menu.width) / 2),
                y: max(margin, (container.height - menu.height) / 2)
            )
        }
        let x = alignsTrailing ? message.maxX - menu.width : message.minX
        let below = message.maxY + gap
        let above = message.minY - gap - menu.height
        let y: CGFloat
        if below <= maxY {
            y = below
        } else if above >= margin {
            y = above
        } else {
            y = container.height - message.maxY >= message.minY ? maxY : margin
        }
        return CGPoint(x: min(max(x, margin), maxX), y: min(max(y, margin), maxY))
    }

    static func maxMenuSize(in container: CGSize) -> CGSize {
        CGSize(
            width: max(0, container.width - margin * 2),
            height: max(0, container.height - margin * 2)
        )
    }

    /// The point in `container` that the menu grows out of and shrinks back into: the middle of
    /// the message, on the side the menu lines up with.
    static func growthAnchor(message: CGRect?, container: CGSize, alignsTrailing: Bool) -> UnitPoint {
        guard let message, container.width > 0, container.height > 0 else { return .center }
        return UnitPoint(
            x: (alignsTrailing ? message.maxX : message.minX) / container.width,
            y: message.midY / container.height
        )
    }

    /// The part of the message that is on screen, or nil if it is scrolled out of view.
    static func visiblePart(of message: CGRect?, in viewport: CGRect?) -> CGRect? {
        guard let message else { return nil }
        guard let viewport else { return message }
        let visible = message.intersection(viewport)
        return visible.isNull || visible.isEmpty ? nil : visible
    }
}

// MARK: - Finding the pressed message

/// Bounds the open menu needs: the pressed message's and the message list's.
struct MessageMenuAnchors {
    var message: Anchor<CGRect>?
    var viewport: Anchor<CGRect>?
}

struct MessageMenuAnchorKey: PreferenceKey {
    static var defaultValue: MessageMenuAnchors { MessageMenuAnchors() }

    static func reduce(value: inout MessageMenuAnchors, nextValue: () -> MessageMenuAnchors) {
        let next = nextValue()
        value.message = value.message ?? next.message
        value.viewport = value.viewport ?? next.viewport
    }
}

private struct MessageMenuTargetKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Id of the message whose long-press menu is open.
    var messageMenuTargetId: String? {
        get { self[MessageMenuTargetKey.self] }
        set { self[MessageMenuTargetKey.self] = newValue }
    }
}

private struct MessageMenuTarget: ViewModifier {
    let id: String
    @Environment(\.messageMenuTargetId) private var targetId

    func body(content: Content) -> some View {
        content.anchorPreference(key: MessageMenuAnchorKey.self, value: .bounds) { anchor in
            MessageMenuAnchors(message: targetId == id ? anchor : nil)
        }
    }
}

extension View {
    /// Marks what the long-press menu highlights and opens next to for this message.
    func messageMenuTarget(id: String) -> some View {
        modifier(MessageMenuTarget(id: id))
    }

    /// Marks the message list, so parts of a message scrolled out of it are not highlighted.
    func messageMenuViewport() -> some View {
        transformAnchorPreference(key: MessageMenuAnchorKey.self, value: .bounds) { value, anchor in
            value.viewport = anchor
        }
    }
}

// MARK: - Appearing and disappearing

/// Fades, and also grows and shrinks when there is a `growthAnchor`.
struct MessageMenuTransition: Transition {
    var growthAnchor: UnitPoint?

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .scaleEffect(phase.isIdentity || growthAnchor == nil ? 1 : 0.6, anchor: growthAnchor ?? .center)
            .opacity(phase.isIdentity ? 1 : 0)
            // A closing menu must not catch a second tap or hold up the thread.
            .allowsHitTesting(phase != .didDisappear)
    }

    static func animation(isOpening: Bool) -> Animation {
        isOpening ? .spring(duration: 0.3, bounce: 0.2) : .easeOut(duration: 0.2)
    }
}

// MARK: - Menu

/// Long-press menu next to the pressed message. Everything but that message is dimmed.
///
/// The dimming and the menu are two separate views, not one stack, so each gets its own
/// transition. Put this directly in the `ForEach` or `if` that shows and hides it.
struct TapbackPickerOverlay: View {
    /// The space to fill. A fixed size keeps a closing menu in place when the keyboard comes up
    /// for a reply meanwhile.
    let containerSize: CGSize
    /// Visible part of the pressed message, in this view's coordinates.
    var messageFrame: CGRect? = nil
    /// The message hugs the right side of the thread, so the menu does too.
    var alignsTrailing = false
    let current: Tapback?
    /// How often the user added each reaction.
    var reactionCounts: [Tapback: Int] = [:]
    /// False in a 1:1 chat with someone you blocked.
    var canReact = true
    let onPick: (Tapback) -> Void
    /// Opens the picker for any emoji.
    let onMore: () -> Void
    var onReply: (() -> Void)? = nil
    /// Only for text messages.
    var onCopy: (() -> Void)? = nil
    var onSelectText: (() -> Void)? = nil
    /// Pins the message for everyone, or unpins it when `isPinned`.
    var onTogglePin: (() -> Void)? = nil
    var isPinned = false
    /// Bookmarks the message for this person only, or removes that when `isBookmarked`.
    var onToggleBookmark: (() -> Void)? = nil
    var isBookmarked = false
    /// Only for the current user's own text messages.
    var onEdit: (() -> Void)? = nil
    /// Only for the current user's own messages: shows a destructive Delete under the reactions.
    var onDelete: (() -> Void)? = nil
    /// Only for other people's messages.
    var onReport: (() -> Void)? = nil
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var highlightFrame: CGRect? {
        messageFrame?.insetBy(dx: -4, dy: -4)
    }

    private var growthAnchor: UnitPoint {
        MessageMenuPlacement.growthAnchor(
            message: messageFrame, container: containerSize, alignsTrailing: alignsTrailing
        )
    }

    @ViewBuilder
    var body: some View {
        backdrop
            .frame(width: containerSize.width, height: containerSize.height)
            .transition(MessageMenuTransition())
        MessageMenuLayout(messageFrame: messageFrame, alignsTrailing: alignsTrailing) {
            fittedMenu
        }
        .frame(width: containerSize.width, height: containerSize.height)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onDismiss)
        .transition(MessageMenuTransition(growthAnchor: reduceMotion ? nil : growthAnchor))
    }

    private var backdrop: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
            DimmingShape(hole: highlightFrame)
                .fill(.black.opacity(0.35), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            if let highlightFrame {
                RoundedRectangle(cornerRadius: DimmingShape.cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .frame(width: highlightFrame.width, height: highlightFrame.height)
                    .offset(x: highlightFrame.minX, y: highlightFrame.minY)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
    }

    /// Scrolls when large text with the keyboard up needs more height than there is.
    var fittedMenu: some View {
        ViewThatFits(in: .vertical) {
            menu
            ScrollView { menu }
        }
    }

    private var menu: some View {
        VStack(alignment: alignsTrailing ? .trailing : .leading, spacing: 8) {
            if canReact {
                reactions
            }
            if onReply != nil || onCopy != nil || onSelectText != nil || onTogglePin != nil || onToggleBookmark != nil || onEdit != nil || onDelete != nil || onReport != nil {
                actions
            }
        }
    }

    private var reactions: some View {
        ReactionPickerRow(current: current, counts: reactionCounts, onPick: onPick, onMore: onMore)
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            // As wide as the longest action, so every row can be tapped across the whole card.
            actionRows.fixedSize(horizontal: true, vertical: false)
            // Very large text on a narrow phone: full width, long titles wrap.
            actionRows
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var actionRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let onReply {
                actionButton("Reply", systemImage: "arrowshape.turn.up.left", action: onReply)
                    .accessibilityHint("Quotes this message in your next one")
            }
            if let onCopy {
                actionButton("Copy", systemImage: "doc.on.doc", action: onCopy)
            }
            if let onSelectText {
                actionButton("Select Text", systemImage: "text.cursor", action: onSelectText)
                    .accessibilityHint("Opens the message so you can copy part of it")
            }
            if let onTogglePin {
                actionButton(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin", action: onTogglePin)
                    .accessibilityHint(isPinned
                                       ? "Removes this message from the top of the chat for everyone"
                                       : "Keeps this message at the top of the chat for everyone")
            }
            if let onToggleBookmark {
                actionButton(
                    isBookmarked ? "Remove Bookmark" : "Bookmark",
                    systemImage: isBookmarked ? "bookmark.slash" : "bookmark",
                    action: onToggleBookmark
                )
                .accessibilityHint(isBookmarked
                                   ? "Takes this message out of your bookmarks"
                                   : "Saves this message to come back to. Only you can see it")
            }
            if let onEdit {
                actionButton("Edit", systemImage: "pencil", action: onEdit)
                    .accessibilityHint("Changes this message for everyone")
            }
            if let onDelete {
                actionButton("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    .accessibilityHint("Deletes this message for everyone")
            }
            if let onReport {
                actionButton("Report", systemImage: "exclamationmark.bubble", role: .destructive, action: onReport)
                    .accessibilityHint("Sends this message to the Yak Yak team")
            }
        }
        .padding(.vertical, 4)
    }

    private func actionButton(
        _ title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(role == .destructive ? Color.red : Color.primary)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Covers the whole screen, also outside its own frame, except for `hole`.
private struct DimmingShape: Shape {
    static let cornerRadius: CGFloat = 20
    var hole: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect.insetBy(dx: -1000, dy: -1000))
        if let hole {
            // `RoundedRectangle` limits the radius for small messages.
            path.addPath(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous).path(in: hole))
        }
        return path
    }
}

/// Fills the space it gets and puts its one subview next to the message.
private struct MessageMenuLayout: Layout {
    var messageFrame: CGRect?
    var alignsTrailing: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let menuProposal = ProposedViewSize(MessageMenuPlacement.maxMenuSize(in: bounds.size))
        for subview in subviews {
            let origin = MessageMenuPlacement.origin(
                menu: subview.sizeThatFits(menuProposal),
                message: messageFrame,
                container: bounds.size,
                alignsTrailing: alignsTrailing
            )
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: menuProposal
            )
        }
    }
}
