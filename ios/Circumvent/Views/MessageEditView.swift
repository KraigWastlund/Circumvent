import SwiftUI

/// "Edit" from the long-press menu on your own text message, with the same formatting tools
/// as the advanced composer. A sheet of its own, so a half-typed new message stays untouched
/// in the message box.
struct MessageEditView: View {
    let draft: MessageEditDraft
    let onSave: (RichText, MessageEffect?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var controller: RichTextEditorController
    @State private var effect: MessageEffect?

    init(draft: MessageEditDraft, onSave: @escaping (RichText, MessageEffect?) -> Void) {
        self.draft = draft
        self.onSave = onSave
        _controller = State(initialValue: RichTextEditorController(draft.text))
        _effect = State(initialValue: draft.effect)
    }

    var body: some View {
        let limitText = MessageEditing.limitText(for: controller.richText)
        let canSave = MessageEditing.textToSave(controller.richText, effect: effect, for: draft.message) != nil
        NavigationStack {
            VStack(alignment: .leading, spacing: 4) {
                if let note = limitText ?? draft.errorText {
                    EditorNote(text: note)
                }
                RichTextEditor(controller: controller)
                MessageEffectBar(selection: $effect)
            }
            .appScreenBackground()
            .navigationTitle("Edit Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                }
            }
        }
        .presentationDetents([.large])
        // A stray swipe down shouldn't throw away changes; Cancel does that.
        .interactiveDismissDisabled(canSave || limitText != nil)
    }

    private func save() {
        let entered = controller.finish()
        // Ending dictation may have added words.
        guard MessageEditing.limitText(for: entered) == nil else { return }
        if let newText = MessageEditing.textToSave(entered, effect: effect, for: draft.message) {
            onSave(newText, effect)
        }
        dismiss()
    }
}
