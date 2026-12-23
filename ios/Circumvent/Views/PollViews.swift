import SwiftUI

/// A poll inside a message: the question, and choices to tap with live results.
struct PollBubbleContent: View {
    let results: PollResults
    /// False once the user can't write in this chat.
    var canVote = true
    var onVote: (Int) -> Void = { _ in }
    var onShowVotes: () -> Void = {}
    var onLongPress: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(results.question)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "chart.bar.xaxis")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PollMessage.previewText(for: Poll(question: results.question, options: [])))
            .accessibilityAction(named: "React", onLongPress)

            ForEach(results.options) { option in
                PollOptionRow(option: option)
                    .contentShape(Rectangle())
                    .onTapGesture { if canVote { onVote(option.index) } }
                    // On the row too: its tap would otherwise win from the poll's long press.
                    .onLongPressGesture(perform: onLongPress)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(option.text), \(option.countText)")
                    .accessibilityAddTraits(option.isMine ? [.isButton, .isSelected] : .isButton)
                    .accessibilityHint(!canVote ? "" : option.isMine ? "Takes back your vote" : "Votes for this")
                    .accessibilityAction { if canVote { onVote(option.index) } }
            }

            HStack(spacing: 4) {
                Text(results.totalText)
                if results.total > 0 {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                }
            }
            .font(.caption.weight(.medium))
            .frame(minHeight: 28)
            .contentShape(Rectangle())
            .onTapGesture { if results.total > 0 { onShowVotes() } }
            .onLongPressGesture(perform: onLongPress)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(results.totalText)
            .accessibilityAddTraits(results.total > 0 ? .isButton : [])
            .accessibilityHint(results.total > 0 ? "Shows who voted" : "")
            .accessibilityAction { if results.total > 0 { onShowVotes() } }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(maxWidth: 300, alignment: .leading)
        .contentShape(Rectangle())
        .onLongPressGesture(perform: onLongPress)
        .animation(.easeOut(duration: 0.2), value: results)
    }
}

/// One choice. Drawn in the surrounding text color, so it fits every bubble color.
private struct PollOptionRow: View {
    let option: PollResults.Option

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: option.isMine ? "checkmark.circle.fill" : "circle")
                Text(option.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(option.voterIds.count)")
                    .monospacedDigit()
            }
            .font(.subheadline)
            Capsule()
                .opacity(0.18)
                .frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule()
                            .frame(width: geometry.size.width * option.share)
                    }
                }
        }
        .padding(.vertical, 4)
    }
}

/// Who voted for what. Keeps up with new votes while it is open.
struct PollVotesView: View {
    let results: PollResults
    let name: (String) -> String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(results.options) { option in
                Section {
                    if option.voterIds.isEmpty {
                        Text("No votes")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(option.voterIds, id: \.self) { uid in
                            Text(name(uid))
                        }
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(option.text)
                        Spacer()
                        Text(option.countText)
                    }
                    .textCase(nil)
                }
            }
            .navigationTitle(results.question)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// "Poll" in the + menu opens this.
struct PollComposerView: View {
    let onSend: (Poll) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: PollDraft
    @State private var didSend = false
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case question
        case option(UUID)
    }

    init(draft: PollDraft, onSend: @escaping (Poll) -> Void, onCancel: @escaping () -> Void) {
        self.onSend = onSend
        self.onCancel = onCancel
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Question") {
                    TextField("Pizza or tacos?", text: $draft.question, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focus, equals: .question)
                }
                Section {
                    ForEach($draft.options) { $option in
                        optionField($option)
                    }
                    if draft.canAddOption {
                        Button("Add Choice", systemImage: "plus.circle.fill", action: addOption)
                    }
                } header: {
                    Text("Choices")
                } footer: {
                    if let problem = draft.problem {
                        Text(problem)
                            .foregroundStyle(.red)
                    } else {
                        Text("Everyone in this chat can vote and see who voted for what.")
                    }
                }
            }
            .appScreenBackground(grouped: true)
            .navigationTitle("New Poll")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: send)
                        .disabled(draft.poll == nil)
                }
            }
        }
        .interactiveDismissDisabled(!draft.isBlank)
        .onAppear { focus = .question }
    }

    private func optionField(_ option: Binding<PollDraft.Option>) -> some View {
        let id = option.wrappedValue.id
        let number = (draft.options.firstIndex { $0.id == id } ?? 0) + 1
        return HStack {
            TextField("Choice \(number)", text: option.text)
                .focused($focus, equals: .option(id))
                .submitLabel(.next)
                .onSubmit { focusNext(after: id) }
            if draft.canRemoveOption {
                Button {
                    draft.options.removeAll { $0.id == id }
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Remove choice \(number)")
            }
        }
    }

    private func focusNext(after id: UUID) {
        guard let index = draft.options.firstIndex(where: { $0.id == id }) else { return }
        if index + 1 < draft.options.count {
            focus = .option(draft.options[index + 1].id)
        } else if draft.canAddOption, !draft.options[index].text.isEmpty {
            addOption()
        }
    }

    private func addOption() {
        let option = PollDraft.Option()
        draft.options.append(option)
        // Once its field exists.
        Task { focus = .option(option.id) }
    }

    private func send() {
        guard !didSend, let poll = draft.poll else { return }
        didSend = true
        onSend(poll)
        dismiss()
    }
}
