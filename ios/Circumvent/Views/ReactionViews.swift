import SwiftUI
import UIKit

/// The reactions in the long-press menu, and a + that opens `EmojiReactionPicker`.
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

/// Opens the emoji keyboard; the first emoji typed becomes the reaction.
struct EmojiReactionPicker: View {
    let onPick: (Tapback) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    EmojiInputField(onPick: onPick)
                        .frame(width: 72, height: 64)
                        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16))
                    Text(EmojiInputField.isEmojiKeyboardOn
                         ? "Tap an emoji to react with it."
                         : "To pick an emoji, turn on the Emoji keyboard in Settings > General > Keyboard > Keyboards.")
                        .font(.subheadline)
                        .foregroundStyle(Color.smallPrint)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
            .navigationTitle("Choose a Reaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(220)])
    }
}

private struct EmojiInputField: UIViewRepresentable {
    let onPick: (Tapback) -> Void

    static var isEmojiKeyboardOn: Bool { EmojiTextField.emojiInputMode != nil }

    func makeUIView(context: Context) -> EmojiTextField {
        let field = EmojiTextField()
        field.onPick = onPick
        field.font = .systemFont(ofSize: 36)
        field.textAlignment = .center
        field.autocorrectionType = .no
        field.accessibilityLabel = "Emoji"
        return field
    }

    func updateUIView(_ field: EmojiTextField, context: Context) {
        field.onPick = onPick
    }
}

/// Text field that opens with the emoji keyboard when the user has it turned on, and reports the
/// first emoji it gets instead of showing it. It has to be a text field: for a plain `UIKeyInput`
/// view, iOS leaves Search Emoji out of the keyboard.
final class EmojiTextField: UITextField, UITextFieldDelegate {
    var onPick: ((Tapback) -> Void)?
    private var hasPicked = false

    static var emojiInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // UIKit only asks for `textInputMode` when there is an identifier.
    override var textInputContextIdentifier: String? { "emoji-reaction" }
    override var textInputMode: UITextInputMode? { Self.emojiInputMode ?? super.textInputMode }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    private func pickFirstEmoji(in text: String) {
        // Once: a second quick tap while the sheet closes would undo or replace the reaction.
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

    /// No menu: tapping the empty field showed one with only AutoFill, over the sheet's title (#189).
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
