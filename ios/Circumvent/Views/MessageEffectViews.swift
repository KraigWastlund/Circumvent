import SwiftUI

/// Plays the current effect over the view it is laid on, and never catches touches. With Reduce
/// Motion (or Dim Flashing Lights, for effects that flash) it only names the effect for a moment.
struct MessageEffectOverlay: View {
    let player: MessageEffectPlayer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDimFlashingLights) private var dimFlashingLights

    var body: some View {
        GeometryReader { geometry in
            if let playback = player.current {
                let effect = playback.effect
                Group {
                    if reduceMotion || (dimFlashingLights && effect.flashes) {
                        hint(for: effect)
                    } else if !effect.movesMessage {
                        let origin = geometry.frame(in: .global).origin
                        TimelineView(.animation) { timeline in
                            MessageEffectFrame(
                                effect: effect,
                                time: timeline.date.timeIntervalSince(playback.startedAt),
                                litFrame: player.litFrames[playback.messageId]?.offsetBy(dx: -origin.x, dy: -origin.y)
                            )
                        }
                    }
                }
                .id(playback.id)
            }
        }
        // A canvas can draw outside itself, here over the title and the message box.
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func hint(for effect: MessageEffect) -> some View {
        Text("\(effect.emoji) \(effect.title)")
            .font(.headline)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 12)
            .frame(maxWidth: .infinity)
    }
}

/// Shakes the chat for Boom and Slam.
struct MessageEffectShake: ViewModifier {
    let player: MessageEffectPlayer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: player.shakes) { view, x in
            view.offset(x: reduceMotion ? 0 : x)
        } keyframes: { _ in
            KeyframeTrack {
                // Slam lands first.
                LinearKeyframe(0, duration: player.current?.effect == .slam ? 0.18 : 0.02)
                for x in [10.0, -9, 7, -6, 4, -2, 0] {
                    CubicKeyframe(x, duration: 0.06)
                }
            }
        }
    }
}

extension View {
    /// Goes on what counts as the message itself (bubble, note…): moves it for Shout and Slam, and
    /// tells the player when it is on screen.
    /// - Parameters:
    ///   - growth: How big Shout makes it.
    ///   - anchor: Where it grows from.
    @ViewBuilder
    func messageEffect(
        _ message: Message, player: MessageEffectPlayer?, growth: CGFloat = 1.12, anchor: UnitPoint = .center
    ) -> some View {
        if let player, let effect = message.effect {
            modifier(MessageEffectBody(
                id: message.id, senderId: message.senderId, effect: effect, createdAt: message.createdAt, player: player,
                growth: growth, anchor: anchor
            ))
        } else {
            self
        }
    }

    /// Goes on the text of a message, inside its long press: Invisible Ink covers it.
    @ViewBuilder
    func invisibleInk(_ message: Message, player: MessageEffectPlayer?) -> some View {
        if let player, message.effect == .invisibleInk {
            modifier(InvisibleInkCover(isHidden: player.isHidden(message)))
        } else {
            self
        }
    }

    /// Tapping a message that has an effect plays it again.
    @ViewBuilder
    func messageEffectTap(_ message: Message, player: MessageEffectPlayer?) -> some View {
        if let player, let effect = message.effect {
            modifier(MessageEffectTap(id: message.id, effect: effect, player: player))
        } else {
            self
        }
    }

    /// Badge with the effect's symbol on the bottom right corner of a bubble or card, so people
    /// know there is something to tap. It stays inside the margin around the text and sticks out
    /// of the corner for the rest. Goes inside `messageEffect`, to move along with the message.
    /// - Parameter makesRoom: Moves what is below the bubble down by as much as the badge sticks out.
    @ViewBuilder
    func messageEffectBadge(
        _ message: Message, player: MessageEffectPlayer?, makesRoom: Bool = false, onLongPress: @escaping () -> Void
    ) -> some View {
        if let player, let effect = message.effect {
            modifier(MessageEffectBadge(
                message: message, effect: effect, player: player, makesRoom: makesRoom, onLongPress: onLongPress
            ))
        } else {
            self
        }
    }

    /// The same symbol for messages without a bubble: right after the end of the text, which
    /// makes room for it. Goes inside `messageEffectTap`.
    @ViewBuilder
    func messageEffectMarkerBeside(_ message: Message, player: MessageEffectPlayer?) -> some View {
        if player != nil, let effect = message.effect {
            HStack(alignment: .bottom, spacing: 6) {
                self
                MessageEffectMarker(effect: effect)
            }
        } else {
            self
        }
    }
}

/// The effect's symbol in a small circle, which keeps it visible on every bubble color and photo.
private struct MessageEffectMarker: View {
    static let baseSize: CGFloat = 18
    /// Larger would get in the way of what is around the bubble.
    static let maxSize: CGFloat = 22

    let effect: MessageEffect
    @ScaledMetric(relativeTo: .caption2) private var scaledSize = baseSize

    var body: some View {
        let size = min(max(scaledSize, Self.baseSize), Self.maxSize)
        Text(effect.emoji)
            .font(.system(size: size * 0.6))
            .fixedSize()
            .frame(width: size, height: size)
            // Light in dark mode too: Invisible Ink's dotted face hardly shows on black.
            .background(Color(white: 0.95), in: Circle())
            .overlay { Circle().strokeBorder(.black.opacity(0.2), lineWidth: 0.5) }
            // The message's hint names the effect.
            .accessibilityHidden(true)
    }
}

private struct MessageEffectBadge: ViewModifier {
    /// Least space between the edge of a bubble or card and its text, at the sides.
    private static let textMargin: CGFloat = 12
    private static let overhang = MessageEffectMarker.baseSize - textMargin

    let message: Message
    let effect: MessageEffect
    let player: MessageEffectPlayer
    let makesRoom: Bool
    let onLongPress: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                MessageEffectMarker(effect: effect)
                    .contentShape(Circle())
                    .onLongPressGesture(perform: onLongPress)
                    .messageEffectTap(message, player: player)
                    // Its inner edge stays at the text's margin when it is larger.
                    .alignmentGuide(.trailing) { _ in Self.textMargin }
                    .alignmentGuide(.bottom) { _ in Self.textMargin }
            }
            .padding(.bottom, makesRoom ? Self.overhang : 0)
    }
}

private struct MessageEffectBody: ViewModifier {
    let id: String
    let senderId: String
    let effect: MessageEffect
    let createdAt: Date
    let player: MessageEffectPlayer
    let growth: CGFloat
    let anchor: UnitPoint

    /// Enough of it is inside the visible part of the list.
    @State private var isInView = false
    @State private var isLaidOut = false

    private struct Status: Equatable {
        var isShown: Bool
        var effect: MessageEffect
        var createdAt: Date
    }

    func body(content: Content) -> some View {
        content
            .modifier(MessageEffectMotion(
                effect: effect, trigger: player.bubblePlays[id] ?? 0, growth: growth, anchor: anchor
            ))
            .onGeometryChange(for: Bool.self) { geometry in
                guard let visible = geometry.bounds(of: .scrollView) else { return false }
                let height = CGRect(origin: .zero, size: geometry.size).intersection(visible).height
                return height > 0 && height >= min(geometry.size.height, visible.height) * 0.6
            } action: { isInView = $0 }
            .onGeometryChange(for: CGRect?.self) { geometry in
                effect == .spotlight ? geometry.frame(in: .global) : nil
            } action: { player.litFrames[id] = $0 }
            // A row that comes back in the same place doesn't report its geometry again.
            .onAppear { isLaidOut = true }
            .onDisappear {
                isLaidOut = false
                player.messageHidden(id)
            }
            .onChange(
                of: Status(isShown: isInView && isLaidOut, effect: effect, createdAt: createdAt), initial: true
            ) { _, status in
                if status.isShown {
                    player.messageShown(id, effect: status.effect, createdAt: status.createdAt, senderId: senderId)
                } else {
                    player.messageHidden(id)
                }
            }
    }
}

/// Shout and Slam.
private struct MessageEffectMotion: ViewModifier {
    let effect: MessageEffect
    let trigger: Int
    let growth: CGFloat
    let anchor: UnitPoint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Pose {
        var scale: CGFloat = 1
        var x: CGFloat = 0
        var opacity: Double = 1
    }

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Pose(), trigger: trigger) { view, pose in
            let shown = reduceMotion ? Pose() : pose
            view
                .scaleEffect(shown.scale, anchor: anchor)
                .offset(x: shown.x)
                .opacity(shown.opacity)
        } keyframes: { _ in
            KeyframeTrack(\.scale) { scale }
            KeyframeTrack(\.x) { shake }
            KeyframeTrack(\.opacity) { fade }
        }
    }

    @KeyframeTrackContentBuilder<CGFloat>
    private var scale: some KeyframeTrackContent<CGFloat> {
        if effect == .slam {
            MoveKeyframe(2.2)
            CubicKeyframe(1, duration: 0.18)
            CubicKeyframe(0.94, duration: 0.07)
            SpringKeyframe(1, duration: 0.4, spring: .bouncy)
        } else {
            SpringKeyframe(growth, duration: 0.3, spring: .bouncy)
            LinearKeyframe(growth, duration: 0.7)
            CubicKeyframe(1, duration: 0.3)
        }
    }

    @KeyframeTrackContentBuilder<CGFloat>
    private var shake: some KeyframeTrackContent<CGFloat> {
        let steps: [CGFloat] = effect == .shout ? [5, -5, 5, -5, 5, -5, 5, -5, 4, -3, 0] : [0]
        LinearKeyframe(0, duration: 0.2)
        for x in steps {
            LinearKeyframe(x, duration: 0.07)
        }
    }

    @KeyframeTrackContentBuilder<Double>
    private var fade: some KeyframeTrackContent<Double> {
        MoveKeyframe(effect == .slam ? 0 : 1)
        LinearKeyframe(1, duration: 0.12)
    }
}

private struct MessageEffectTap: ViewModifier {
    let id: String
    let effect: MessageEffect
    let player: MessageEffectPlayer
    @Environment(\.messageMenuTargetId) private var menuTargetId

    func body(content: Content) -> some View {
        content
            .onTapGesture {
                // Lifting the finger after the long press that opened the menu.
                guard menuTargetId == nil else { return }
                player.tapped(id, effect: effect)
            }
            .accessibilityHint(effect.spokenHint)
    }
}

/// Drifting specks in place of the text.
private struct InvisibleInkCover: ViewModifier {
    let isHidden: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .blur(radius: isHidden && !reduceMotion ? 6 : 0)
            .opacity(isHidden ? 0 : 1)
            // Not its links either.
            .allowsHitTesting(!isHidden)
            .accessibilityHidden(isHidden)
            .overlay {
                if isHidden {
                    specks
                        .contentShape(Rectangle())
                        .accessibilityElement()
                        .accessibilityLabel(MessageEffect.hiddenLabel)
                        .accessibilityAddTraits(.isButton)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.5), value: isHidden)
    }

    private var specks: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let count = min(1500, Int(size.width * size.height / 22))
                // Three groups that twinkle in turn.
                var groups = [Path(), Path(), Path()]
                for index in 0..<count {
                    let seed = Double(index)
                    // Spread evenly without random numbers.
                    let x = (seed * 0.754877666).truncatingRemainder(dividingBy: 1) * size.width
                    let y = (seed * 0.569840296).truncatingRemainder(dividingBy: 1) * size.height
                    let speck = CGPoint(x: x + sin(time * 1.3 + seed) * 3, y: y + cos(time * 1.1 + seed * 1.7) * 3)
                    groups[index % 3].addEllipse(in: CGRect(x: speck.x, y: speck.y, width: 1.8, height: 1.8))
                }
                for (index, group) in groups.enumerated() {
                    var layer = context
                    layer.opacity = 0.6 + 0.35 * sin(time * 3 + Double(index) * 2.1)
                    layer.fill(group, with: .foreground)
                }
            }
        }
    }
}
