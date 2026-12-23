import SwiftUI
import UIKit

/// The message field: a pill for one line, a rounded rectangle as it grows. Past the line
/// limit it scrolls inside and follows the cursor.
struct ComposerTextField: View {
    @Binding var text: String
    var controller: ComposerController?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Half the one-line height at the default text size. Fixed (unlike a capsule), so the
    /// corners never curve into the first and last lines of a tall field.
    private static let cornerRadius: CGFloat = 18

    var body: some View {
        ComposerTextInput(
            text: $text,
            controller: controller,
            maxLines: Self.maxLines(
                isShortScreen: verticalSizeClass == .compact,
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
            )
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Color(.secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        )
    }

    /// Fewer lines where seven wouldn't fit above the keyboard: iPhone landscape and the
    /// accessibility text sizes.
    static func maxLines(isShortScreen: Bool, isAccessibilitySize: Bool) -> Int {
        switch (isShortScreen, isAccessibilitySize) {
        case (false, false): return 7
        case (false, true): return 4
        case (true, false): return 3
        case (true, true): return 1
        }
    }
}

/// Lets the chat screen take the message out of the box when Send is tapped.
@MainActor
final class ComposerController {
    fileprivate(set) weak var inputView: ComposerInputView?

    /// Brings up the keyboard.
    func focus() {
        inputView?.textView.becomeFirstResponder()
    }

    /// The text as it is now. Nil when no box is on screen.
    func currentText() -> String? {
        inputView?.currentText()
    }

    /// The final text, leaving the box empty. Nil when no box is on screen.
    func takeText() -> String? {
        inputView?.takeText()
    }
}

private struct ComposerTextInput: UIViewRepresentable {
    @Binding var text: String
    let controller: ComposerController?
    let maxLines: Int

    func makeUIView(context: Context) -> ComposerInputView {
        ComposerInputView()
    }

    func updateUIView(_ view: ComposerInputView, context: Context) {
        controller?.inputView = view
        view.onTextChange = { text = $0 }
        view.showText(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerInputView, context: Context) -> CGSize? {
        // Any width is fine when none is proposed; the row always proposes one.
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 200, height: 0)).width
        guard width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: uiView.height(forWidth: width, maxLines: maxLines))
    }
}

/// Holds the message text view. A SwiftUI `TextField` isn't enough here: iOS dictation keeps
/// writing into the field it started in after Send clears it (#7). Owning the text view means
/// a dictated message can be sent by swapping in a fresh one, so late words land in the
/// discarded view. Words that still follow the keyboard into the new one are caught by
/// `DictationEcho`.
final class ComposerInputView: UIView, UITextViewDelegate, NSTextStorageDelegate {
    var onTextChange: ((String) -> Void)?
    private(set) var textView = ComposerTextView()

    private let placeholder = UILabel()
    private let now: () -> Date
    private var echo = DictationEcho()
    /// Text last exchanged with `onTextChange` / `showText`.
    private var knownText = ""
    /// Whole words were added at once, as dictation does (so do swipe typing and suggestions).
    private var hasWordInserts = false
    /// The keyboard reported dictation while the current text was entered.
    private var sawDictation = false

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
        super.init(frame: .zero)
        placeholder.text = "iMessage"
        placeholder.font = .preferredFont(forTextStyle: .body)
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false
        addSubview(placeholder)
        install(textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows text set by the app. Ignored when it is only the app repeating what the box reported.
    func showText(_ text: String) {
        guard text != knownText else { return }
        echo.reset()
        hasWordInserts = false
        sawDictation = false
        knownText = text
        setText(text)
    }

    func currentText() -> String {
        syncFromTextView()
        return textView.text ?? ""
    }

    /// Returns the final text and leaves the box empty, with the keyboard still up.
    func takeText() -> String {
        syncFromTextView()
        let shown = textView.text ?? ""
        let mayBeDictated = hasWordInserts || sawDictation || textView.isDictating
        let wasDictating = sawDictation || textView.isDictating
        var final = shown

        if mayBeDictated {
            let old = textView
            let new = ComposerTextView()
            stopObserving(old)
            install(new)
            layoutTextView()
            // Moving the keyboard to the new view ends dictation in the old one, which can add
            // its last words. It can also drop words that weren't final; keep those.
            if old.isFirstResponder { new.becomeFirstResponder() }
            let ended = old.text ?? ""
            if ended.count > shown.count { final = ended }
            old.removeFromSuperview()
        } else {
            setText("")
        }

        hasWordInserts = false
        sawDictation = false
        echo.messageSent(final, mayBeDictated: mayBeDictated, wasDictating: wasDictating, now: now())
        report("")
        return final
    }

    func height(forWidth width: CGFloat, maxLines: Int) -> CGFloat {
        let lineHeight = (textView.font ?? .preferredFont(forTextStyle: .body)).lineHeight
        let content = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return ceil(min(max(content, lineHeight), lineHeight * CGFloat(maxLines)))
    }

    // MARK: Text changes

    func textViewDidChange(_ changed: UITextView) {
        guard changed === textView else { return }
        syncFromTextView()
    }

    /// Also catches text written without telling the delegate.
    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        // The storage can't be changed while it is still processing this edit.
        DispatchQueue.main.async { [weak self] in self?.syncFromTextView() }
    }

    private func syncFromTextView() {
        let text = textView.text ?? ""
        guard text != knownText else { return }

        let wasPasted = textView.isPasting
        if wasPasted {
            echo.reset()
        } else if echo.shouldClear(draft: text, now: now()) {
            setText("")
            hasWordInserts = false
            sawDictation = false
            report("")
            return
        }

        if text.isEmpty {
            hasWordInserts = false
            sawDictation = false
        } else {
            if !wasPasted, DictationEcho.insertedText(from: knownText, to: text).count > 1 {
                hasWordInserts = true
            }
            if textView.isDictating { sawDictation = true }
        }
        report(text)
    }

    private func report(_ text: String) {
        placeholder.isHidden = !(textView.text ?? "").isEmpty
        invalidateIntrinsicContentSize()
        guard text != knownText else { return }
        knownText = text
        onTextChange?(text)
    }

    private func setText(_ text: String) {
        textView.text = text
        placeholder.isHidden = !text.isEmpty
        invalidateIntrinsicContentSize()
    }

    // MARK: Text view

    private func install(_ view: ComposerTextView) {
        textView = view
        view.delegate = self
        view.textStorage.delegate = self
        view.accessibilityLabel = placeholder.text
        placeholder.isHidden = false
        addSubview(view)
    }

    private func stopObserving(_ view: ComposerTextView) {
        view.delegate = nil
        view.textStorage.delegate = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutTextView()
    }

    private func layoutTextView() {
        placeholder.frame = CGRect(
            x: 0, y: 0, width: bounds.width, height: ceil(placeholder.font.lineHeight)
        )
        guard textView.frame != bounds else { return }
        textView.frame = bounds
        textView.layoutIfNeeded()
        // The view scrolls for a new line before it grows to fit it; undo that.
        let maxOffset = max(0, textView.contentSize.height - bounds.height)
        if textView.contentOffset.y > maxOffset {
            textView.contentOffset.y = maxOffset
        }
    }
}

/// A plain text view without its own insets or background.
final class ComposerTextView: UITextView {
    /// A paste is in progress. Pasted text is always meant, even right after sending the same.
    private(set) var isPasting = false

    var isDictating: Bool { textInputMode?.primaryLanguage == "dictation" }

    init() {
        super.init(frame: .zero, textContainer: nil)
        font = .preferredFont(forTextStyle: .body)
        adjustsFontForContentSizeCategory = true
        textColor = .label
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func paste(_ sender: Any?) {
        isPasting = true
        super.paste(sender)
        isPasting = false
    }
}
