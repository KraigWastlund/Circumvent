import SwiftUI

/// The format button beside the message box opens this: the draft in a larger editor with
/// formatting tools. Closing it any way other than Send gives the draft back.
struct AdvancedComposerView: View {
    let mentionCandidates: [MentionCandidate]
    let onChange: (RichText, MessageEffect?) -> Void
    let onSend: (RichText, MessageEffect?) -> Void
    /// Closed without sending.
    let onClose: (RichText, MessageEffect?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var controller: RichTextEditorController
    @State private var effect: MessageEffect?
    @State private var didSend = false

    init(
        draft: RichText,
        effect: MessageEffect? = nil,
        mentionCandidates: [MentionCandidate] = [],
        plainMentions: PlainMentions? = nil,
        onChange: @escaping (RichText, MessageEffect?) -> Void,
        onSend: @escaping (RichText, MessageEffect?) -> Void,
        onClose: @escaping (RichText, MessageEffect?) -> Void
    ) {
        self.mentionCandidates = mentionCandidates
        self.onChange = onChange
        self.onSend = onSend
        self.onClose = onClose
        _controller = State(initialValue: RichTextEditorController(
            draft, mentionPeople: mentionCandidates, plainMentions: plainMentions
        ))
        _effect = State(initialValue: effect)
    }

    var body: some View {
        let limitText = MessageEditing.limitText(for: controller.richText)
        NavigationStack {
            VStack(alignment: .leading, spacing: 4) {
                if let limitText {
                    EditorNote(text: limitText)
                }
                RichTextEditor(controller: controller, mentionCandidates: mentionCandidates)
                MessageEffectBar(selection: $effect)
            }
            .appScreenBackground()
            .navigationTitle("Format Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityHint("Keeps your draft in the message box")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: send)
                        .disabled(controller.richText.isBlank || limitText != nil)
                }
            }
        }
        .presentationDetents([.large])
        .onChange(of: controller.richText) { _, value in
            if !didSend { onChange(value, effect) }
        }
        .onChange(of: effect) { _, value in
            if !didSend { onChange(controller.richText, value) }
        }
        .onDisappear {
            if !didSend { onClose(controller.finish(), effect) }
        }
    }

    private func send() {
        guard !didSend else { return }
        let message = controller.finish()
        // Ending dictation may have added words.
        guard !message.isBlank, MessageEditing.limitText(for: message) == nil else { return }
        didSend = true
        onSend(message, effect)
        dismiss()
    }
}

/// Red line above an editor: why the message can't be sent or saved.
struct EditorNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.red)
            .padding(.horizontal, 16)
            .padding(.top, 8)
    }
}
