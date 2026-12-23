import SwiftUI

/// "Edit" from the long-press menu on your own text message. A sheet of its own, so a
/// half-typed new message stays untouched in the message box.
struct MessageEditView: View {
    let draft: MessageEditDraft
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool
    @State private var text: String

    init(draft: MessageEditDraft, onSave: @escaping (String) -> Void) {
        self.draft = draft
        self.onSave = onSave
        _text = State(initialValue: draft.text)
    }

    private var isTooLong: Bool { MessageEditing.isTooLong(text) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 4) {
                if isTooLong {
                    note("Messages can be up to \(MessageEditing.maxLength) characters.")
                } else if let errorText = draft.errorText {
                    note(errorText)
                }
                TextEditor(text: $text)
                    .focused($isFocused)
                    .padding(.horizontal, 12)
                    .accessibilityLabel("Message")
            }
            .padding(.top, 8)
            .navigationTitle("Edit Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(MessageEditing.textToSave(text, for: draft.message) == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
        // A stray swipe down shouldn't throw away changes; Cancel does that.
        .interactiveDismissDisabled(MessageEditing.textToSave(text, for: draft.message) != nil || isTooLong)
        .onAppear { isFocused = true }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.red)
            .padding(.horizontal, 16)
    }

    private func save() {
        // Before reading the text: ending dictation can still add its last words.
        _ = KeyboardDictation.endIfActive()
        if let newText = MessageEditing.textToSave(text, for: draft.message) {
            onSave(newText)
        }
        dismiss()
    }
}
