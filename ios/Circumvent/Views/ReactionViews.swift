import SwiftUI
import UIKit

/// The reactions in the long-press menu, and a + that opens the emoji keyboard (`EmojiReactionKeyboard`).
struct ReactionPickerRow: View {
    let current: Tapback?
    /// How often the user added each reaction: the most used come first.
    var counts: [Tapback: Int] = [:]
    let onPick: (Tapback) -> Void
    let onMore: () -> Void

    private static let cellSize: CGFloat = 46

    /// Two rows, so all of them fit next to each other on the narrowest iPhone.
    private var rows: [[Tapback]] {
        let choices = TapbackLogic.menuChoices(current: current, counts: counts)
        let perRow = (choices.count + 2) / 2
        return [Array(choices.prefix(perRow)), Array(choices.dropFirst(perRow))]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 4) {
                    ForEach(rows[index], id: \.self, content: reactionButton)
                    if index == rows.count - 1 { moreButton }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func reactionButton(_ tapback: Tapback) -> some View {
        Button {
            onPick(tapback)
        } label: {
            Text(tapback.emoji)
                .font(.system(size: 30))
                .frame(width: Self.cellSize, height: Self.cellSize)
                .background(current == tapback ? Color.accentColor.opacity(0.2) : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current == tapback ? .isSelected : [])
        .accessibilityHint(current == tapback ? "Removes your reaction" : "")
    }

    private var moreButton: some View {
        Button(action: onMore) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(Color(.tertiarySystemFill), in: Circle())
                .frame(width: Self.cellSize, height: Self.cellSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More reactions")
        .accessibilityHint("Lets you react with any emoji")
    }
}

/// While `target` is set, brings up the system emoji keyboard right over the chat, with nothing of the
/// app's own around it (#192). The first emoji entered becomes the reaction. Closing the keyboard or
/// tapping in the chat clears `target` without reacting.
struct EmojiReactionKeyboard: ViewModifier {
    @Binding var target: Message?
    let onPick: (Tapback, Message) -> Void

    /// Stays on while the keyboard slides away.
    @State private var coversChat = false

    /// A little longer than the keyboard takes to slide away.
    private static let closingTime: Duration = .milliseconds(600)

    func body(content: Content) -> some View {
        let isEmojiKeyboardOn = target != nil && EmojiTextField.emojiInputMode != nil
        content
            // The keyboard covers the message box instead of pushing it up: it isn't typing into it.
            .ignoresSafeArea(isEmojiKeyboardOn || coversChat ? .keyboard : [], edges: .bottom)
            .background(alignment: .top) {
                if let target, isEmojiKeyboardOn {
                    EmojiInputField(
                        onPick: { tapback in
                            onPick(tapback, target)
                            close(target)
                        },
                        onClose: { close(target) }
                    )
                    .frame(width: 1, height: 1)
                    .id(target.id)
                }
            }
            .task(id: isEmojiKeyboardOn) {
                if isEmojiKeyboardOn {
                    coversChat = true
                } else if coversChat {
                    try? await Task.sleep(for: Self.closingTime)
                    if !Task.isCancelled { coversChat = false }
                }
            }
            .alert("Emoji Keyboard Is Off", isPresented: Binding(
                get: { target != nil && !isEmojiKeyboardOn },
                set: { if !$0 { target = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("To pick an emoji, turn on the Emoji keyboard in Settings > General > Keyboard > Keyboards.")
            }
    }

    /// Only for the message the keyboard was opened for: by now it can be up for another one.
    private func close(_ message: Message) {
        if target?.id == message.id { target = nil }
    }
}

private struct EmojiInputField: UIViewRepresentable {
    let onPick: (Tapback) -> Void
    let onClose: () -> Void

    func makeUIView(context: Context) -> EmojiTextField {
        let field = EmojiTextField()
        field.onPick = onPick
        field.onClose = onClose
        field.autocorrectionType = .no
        field.accessibilityLabel = "Emoji"
        return field
    }

    func updateUIView(_ field: EmojiTextField, context: Context) {
        field.onPick = onPick
        field.onClose = onClose
    }

    static func dismantleUIView(_ field: EmojiTextField, coordinator: ()) {
        field.onClose = nil
        field.resignFirstResponder()
    }
}

/// Invisible text field that opens with the emoji keyboard when the user has it turned on, and reports the
/// first emoji it gets instead of showing it. It has to be a text field: for a plain `UIKeyInput`
/// view, iOS leaves Search Emoji out of the keyboard.
final class EmojiTextField: UITextField, UITextFieldDelegate, UIGestureRecognizerDelegate {
    var onPick: ((Tapback) -> Void)?
    /// The keyboard went away, or the user tapped in the chat.
    var onClose: (() -> Void)?
    private var hasPicked = false
    private var hasEnded = false
    private var isKeyboardUp = false

    /// On the window, so the chat below keeps scrolling. The keyboard has a window of its own.
    private lazy var outsideTap: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedOutside))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        return tap
    }()

    static var emojiInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        tintColor = .clear
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil
        )
        center.addObserver(
            self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil
        )
        // The message box took the keyboard over, so it never hides.
        center.addObserver(
            self, selector: #selector(close), name: UITextView.textDidBeginEditingNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // UIKit only asks for `textInputMode` when there is an identifier.
    override var textInputContextIdentifier: String? { "emoji-reaction" }
    override var textInputMode: UITextInputMode? { Self.emojiInputMode ?? super.textInputMode }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        outsideTap.view?.removeGestureRecognizer(outsideTap)
        guard let window else { return }
        window.addGestureRecognizer(outsideTap)
        if !becomeFirstResponder() {
            // Not in the middle of a SwiftUI update.
            DispatchQueue.main.async { [weak self] in self?.close() }
        }
    }

    @objc private func close() { onClose?() }

    @objc private func tappedOutside() { close() }

    @objc private func keyboardWillShow() { isKeyboardUp = true }

    @objc private func keyboardWillHide() {
        isKeyboardUp = false
        closeIfDismissed()
    }

    /// Needs both. The keyboard also "hides" when it is undocked on iPad, and Search Emoji has a
    /// text field of its own that may take the focus while the keyboard stays up.
    private func closeIfDismissed() {
        if hasEnded, !isKeyboardUp { close() }
    }

    func textFieldDidBeginEditing(_ textField: UITextField) { hasEnded = false }

    func textFieldDidEndEditing(_ textField: UITextField) {
        hasEnded = true
        closeIfDismissed()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        close()
        return false
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }

    // Nothing of the field shows or reacts to touches; it is only there to bring up the keyboard.
    override func caretRect(for position: UITextPosition) -> CGRect { .zero }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

    private func pickFirstEmoji(in text: String) {
        // Once: a second quick tap while the keyboard closes would undo or replace the reaction.
        guard !hasPicked, let tapback = TapbackLogic.firstReaction(in: text) else { return }
        hasPicked = true
        onPick?(tapback)
    }

    // Text inserted this way does not reach the delegate.
    override func insertText(_ text: String) { pickFirstEmoji(in: text) }

    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        pickFirstEmoji(in: string)
        return false
    }

    /// No menu: tapping the empty field showed one with only AutoFill (#189).
    func textField(
        _ textField: UITextField,
        editMenuForCharactersIn range: NSRange,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        UIMenu(children: [])
    }
}

/// Left to right like an `HStack`, continuing on a new line when the width runs out.
struct WrappingRow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        Self.arrange(subviews.map { $0.sizeThatFits(.unspecified) }, spacing: spacing, maxWidth: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let origins = Self.arrange(sizes, spacing: spacing, maxWidth: bounds.width).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    static func arrange(
        _ sizes: [CGSize],
        spacing: CGFloat,
        maxWidth: CGFloat?
    ) -> (size: CGSize, origins: [CGPoint]) {
        // Half a point of slack: the final bounds can be rounded a little below the measured width.
        let limit = (maxWidth ?? .infinity) + 0.5
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, width: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > limit {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            width = max(width, x + size.width)
            lineHeight = max(lineHeight, size.height)
            x += size.width + spacing
        }
        return (CGSize(width: width, height: y + lineHeight), origins)
    }
}
