import SwiftUI
import UIKit

/// How far the thread is pulled to the left to show when each message was sent, like Messages.
/// Only the rows read `offset`, so dragging doesn't update the rest of the thread.
@MainActor
@Observable
final class ThreadTimeReveal {
    private(set) var offset: CGFloat = 0

    /// Views with a sideways drag of their own.
    @ObservationIgnored private let keepOut = NSHashTable<UIView>.weakObjects()

    /// Follows the finger until the times are out, then gives way less and less.
    nonisolated static func offset(translation: CGFloat, width: CGFloat) -> CGFloat {
        let pulled = max(0, -translation)
        guard width > 0, pulled > width else { return pulled }
        let extra = pulled - width
        return width + extra * 0.4 / (1 + extra / width)
    }

    /// Only a drag that is clearly to the left; the rest is scrolling, or going back.
    nonisolated static func startsReveal(translation: CGPoint) -> Bool {
        translation.x < 0 && -translation.x > abs(translation.y) * 1.5
    }

    func drag(translation: CGFloat, width: CGFloat) {
        offset = Self.offset(translation: translation, width: width)
    }

    func release() {
        guard offset != 0 else { return }
        withAnimation(.snappy(duration: 0.3)) { offset = 0 }
    }

    func addKeepOut(_ view: UIView) {
        keepOut.add(view)
    }

    func isKeptOut(_ touch: UITouch) -> Bool {
        keepOut.allObjects.contains { view in
            view.window != nil && view.bounds.contains(touch.location(in: view))
        }
    }
}

// MARK: - Rows

/// Moves a message with the drag and shows its time in the space that opens up on the right.
/// The row's own size and place in the list stay the same.
private struct SentTimeRow: ViewModifier {
    /// nil for a photo that is still being sent: it moves along without a time.
    let time: String?
    /// Read by VoiceOver after the message, as the time can't be seen without the drag.
    let spokenTime: String?

    @Environment(ThreadTimeReveal.self) private var reveal: ThreadTimeReveal?
    @Environment(\.threadSurface) private var surface
    @ScaledMetric(relativeTo: .caption2) private var width = SentTimeMetrics.width

    func body(content: Content) -> some View {
        let offset = reveal?.offset ?? 0
        content
            .offset(x: -offset)
            .overlay(alignment: .trailing) {
                if let time {
                    Text(time)
                        .font(.caption2)
                        .foregroundStyle(surface.captionStyle)
                        .modifier(PhotoChip())
                        .fixedSize()
                        .offset(x: width - offset)
                        .opacity(min(1, offset / width))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let spokenTime {
                    Color.clear
                        .frame(width: 44, height: 12)
                        .allowsHitTesting(false)
                        .accessibilityElement()
                        .accessibilityLabel(spokenTime)
                }
            }
    }
}

private enum SentTimeMetrics {
    /// Room for "11:48 PM" at the default text size, also with its backing over a photo.
    static let width: CGFloat = 72
}

extension View {
    func sentTime(_ time: String?, spoken: String?) -> some View {
        modifier(SentTimeRow(time: time, spokenTime: spoken))
    }

    /// Goes on the content of the thread's scroll view.
    func revealsSentTimes(_ reveal: ThreadTimeReveal, isEnabled: Bool) -> some View {
        modifier(SentTimeDrag(reveal: reveal, isEnabled: isEnabled))
    }

    /// A drag that starts here is this view's own and doesn't show the times.
    func keepsSidewaysDrags() -> some View {
        background { KeepOutArea() }
    }
}

// MARK: - Drag

private struct SentTimeDrag: ViewModifier {
    let reveal: ThreadTimeReveal
    let isEnabled: Bool
    @ScaledMetric(relativeTo: .caption2) private var width = SentTimeMetrics.width

    func body(content: Content) -> some View {
        content
            .background { SentTimePan(reveal: reveal, width: width, isEnabled: isEnabled) }
            .environment(reveal)
    }
}

/// Adds a pan to the scroll view around it. A SwiftUI drag gesture on the thread would keep it
/// from scrolling, or run at the same time (#170).
private struct SentTimePan: UIViewRepresentable {
    let reveal: ThreadTimeReveal
    let width: CGFloat
    let isEnabled: Bool

    func makeCoordinator() -> SentTimePanHandler { SentTimePanHandler(reveal: reveal) }

    func makeUIView(context: Context) -> ScrollViewFinder {
        let view = ScrollViewFinder()
        view.isUserInteractionEnabled = false
        let handler = context.coordinator
        view.onFound = { [weak handler] in handler?.attach(to: $0) }
        return view
    }

    func updateUIView(_ view: ScrollViewFinder, context: Context) {
        context.coordinator.width = width
        context.coordinator.pan.isEnabled = isEnabled
    }

    static func dismantleUIView(_ view: ScrollViewFinder, coordinator: SentTimePanHandler) {
        coordinator.attach(to: nil)
    }
}

private final class ScrollViewFinder: UIView {
    var onFound: (UIScrollView?) -> Void = { _ in }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        var view = superview
        while let current = view, !(current is UIScrollView) { view = current.superview }
        onFound(window == nil ? nil : view as? UIScrollView)
    }
}

@MainActor
final class SentTimePanHandler: NSObject, UIGestureRecognizerDelegate {
    let reveal: ThreadTimeReveal
    var width: CGFloat = 0
    let pan = UIPanGestureRecognizer()

    init(reveal: ThreadTimeReveal) {
        self.reveal = reveal
        super.init()
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.addTarget(self, action: #selector(panned))
    }

    func attach(to scrollView: UIScrollView?) {
        guard pan.view !== scrollView else { return }
        pan.view?.removeGestureRecognizer(pan)
        scrollView?.addGestureRecognizer(pan)
        if scrollView == nil { reveal.release() }
    }

    @objc private func panned() {
        switch pan.state {
        case .began:
            // Start from where the finger is now, so the rows don't jump.
            pan.setTranslation(.zero, in: pan.view)
        case .changed:
            reveal.drag(translation: pan.translation(in: pan.view).x, width: width)
        case .ended, .cancelled, .failed:
            reveal.release()
        default:
            break
        }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !reveal.isKeptOut(touch)
    }

    /// Never together with scrolling, which is the default: whichever starts first wins.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        ThreadTimeReveal.startsReveal(translation: pan.translation(in: pan.view))
    }
}

private struct KeepOutArea: UIViewRepresentable {
    @Environment(ThreadTimeReveal.self) private var reveal: ThreadTimeReveal?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        reveal?.addKeepOut(view)
    }
}
