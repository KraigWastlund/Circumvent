import SwiftUI

/// The format button beside the message box opens this: the draft in a larger editor with
/// formatting tools. Closing it any way other than Send gives the draft back.
struct AdvancedComposerView: View {
    let mentionCandidates: [MentionCandidate]
    let onChange: (RichText) -> Void
    let onSend: (RichText) -> Void
    /// Closed without sending.
    let onClose: (RichText) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var controller: RichTextEditorController
    @State private var didSend = false

    init(
        draft: RichText,
        mentionCandidates: [MentionCandidate] = [],
        onChange: @escaping (RichText) -> Void,
        onSend: @escaping (RichText) -> Void,
        onClose: @escaping (RichText) -> Void
    ) {
        self.mentionCandidates = mentionCandidates
        self.onChange = onChange
        self.onSend = onSend
        self.onClose = onClose
        _controller = State(initialValue: RichTextEditorController(draft))
    }

    var body: some View {
        let limitText = MessageEditing.limitText(for: controller.richText)
        NavigationStack {
            VStack(alignment: .leading, spacing: 4) {
                if let limitText {
                    EditorNote(text: limitText)
                }
                RichTextEditor(controller: controller, mentionCandidates: mentionCandidates)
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
            if !didSend { onChange(value) }
        }
        .onDisappear {
            if !didSend { onClose(controller.finish()) }
        }
    }

    private func send() {
        guard !didSend else { return }
        let message = controller.finish()
        // Ending dictation may have added words.
        guard !message.isBlank, MessageEditing.limitText(for: message) == nil else { return }
        didSend = true
        onSend(message)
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
