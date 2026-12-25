import SwiftUI
import UIKit

/// Names in the unsent message that the user wants to keep as plain text, by
/// `MessageMentions.Match.key`. Shared by the message box and the advanced editor.
@MainActor
final class PlainMentions {
    var keys: Set<String> = []
}

/// Highlights the mentions in a text view and lets a name be made plain text again: by tapping
/// it, or by pressing Backspace right after a name without an @.
///
/// The highlight is drawn behind the text. Changing the text's own attributes while someone
/// types would get in the way of autocorrect and dictation.
@MainActor
final class MentionHighlighter: NSObject, UIGestureRecognizerDelegate {
    let plain: PlainMentions
    /// Who can be mentioned.
    var people: [MentionCandidate] = [] {
        didSet { if people != oldValue { showHighlights() } }
    }
    /// A name was made plain text by hand.
    var onMadePlain: (() -> Void)?
    private(set) var matches: [MessageMentions.Match] = []

    private weak var textView: UITextView?
    private let highlights = MentionHighlightsView()
    private lazy var tap: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        return tap
    }()

    init(plain: PlainMentions) {
        self.plain = plain
        super.init()
    }

    func attach(to view: UITextView) {
        textView?.removeGestureRecognizer(tap)
        textView = view
        highlights.textView = view
        view.insertSubview(highlights, at: 0)
        view.addGestureRecognizer(tap)
        showHighlights()
    }

    /// Call when the text view scrolls or changes size.
    func layout() {
        guard let textView else { return }
        if highlights.frame != textView.bounds { highlights.frame = textView.bounds }
        if !matches.isEmpty { highlights.setNeedsDisplay() }
    }

    func textChanged() {
        guard let textView else { return }
        plain.keys = MessageMentions.stillPlain(
            plain.keys, in: textView.text ?? "", cursor: textView.selectedRange.location
        )
        showHighlights()
    }

    /// Call before the text in `range` is replaced.
    func willChange(_ range: NSRange, to replacement: String) {
        guard replacement.isEmpty, range.length > 0,
              let match = matches.first(where: { !$0.hasAt && $0.range.upperBound == NSMaxRange(range) }),
              range.location > match.range.lowerBound else { return }
        plain.keys.formUnion(MessageMentions.plainKeys(for: match))
    }

    /// The name that was picked is meant as a mention again.
    func picked(_ name: String) {
        plain.keys.remove(MessageMentions.key(MessageMentions.trimmed(name), hasAt: true))
        showHighlights()
    }

    func makePlain(_ match: MessageMentions.Match) {
        plain.keys.formUnion(MessageMentions.plainKeys(for: match))
        showHighlights()
        onMadePlain?()
    }

    private func showHighlights() {
        guard let textView else { return }
        let old = matches
        matches = MessageMentions.highlights(in: textView.text ?? "", people: people, plain: plain.keys)
        highlights.ranges = matches.map(\.range)
        guard matches != old else { return }
        // VoiceOver can't tap a single word.
        textView.accessibilityCustomActions = matches.isEmpty ? nil : matches.map { match in
            UIAccessibilityCustomAction(name: "Don't mention \(match.name)") { [weak self] _ in
                self?.makePlain(match)
                return true
            }
        }
    }

    // MARK: Tapping

    private func match(at point: CGPoint) -> MessageMentions.Match? {
        guard let textView else { return nil }
        return matches.first { match in
            textView.rects(of: match.range).contains { $0.contains(point) }
        }
    }

    @objc private func tapped() {
        guard let textView, let match = match(at: tap.location(in: textView)) else { return }
        makePlain(match)
    }

    /// The tap that only brings up the keyboard changes nothing.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let textView, textView.isFirstResponder else { return false }
        return match(at: touch.location(in: textView)) != nil
    }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

private extension UITextView {
    /// One rectangle for each line the text is on.
    func rects(of range: Range<Int>) -> [CGRect] {
        guard let start = position(from: beginningOfDocument, offset: range.lowerBound),
              let end = position(from: start, offset: range.count),
              let textRange = textRange(from: start, to: end) else { return [] }
        return selectionRects(for: textRange).map(\.rect).filter { $0.width > 0 && !$0.isInfinite && !$0.isNull }
    }
}

/// As large as the visible part of the text view, behind its text.
private final class MentionHighlightsView: UIView {
    weak var textView: UITextView?
    /// Redrawn even when these stay the same: the words around them may have moved them.
    var ranges: [Range<Int>] = [] {
        didSet { if !ranges.isEmpty || !oldValue.isEmpty { setNeedsDisplay() } }
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let textView else { return }
        UIColor(Color.accentColor).withAlphaComponent(0.25).setFill()
        for range in ranges {
            for line in textView.rects(of: range) {
                UIBezierPath(roundedRect: convert(line, from: textView), cornerRadius: 4).fill()
            }
        }
    }
}
