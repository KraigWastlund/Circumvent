import SwiftUI

/// The row in the chat's info that shows the user's own name in this chat and opens the editor.
struct ChatDisplayNameSection: View {
    @Environment(AppSession.self) private var appSession
    let chat: Chat

    var body: some View {
        if let uid = appSession.auth.userId {
            Section {
                NavigationLink {
                    ChatDisplayNameView(chat: chat, uid: uid)
                } label: {
                    LabeledContent {
                        Text(appSession.name(for: uid, in: chat) ?? "")
                    } label: {
                        Label("Display Name", systemImage: "person.text.rectangle")
                    }
                }
                // Nothing about a 1:1 chat can be changed while either person is blocked.
                .disabled(isBlocked)
                .accessibilityIdentifier("chatDisplayName")
            } footer: {
                Text(footer(uid: uid)).foregroundStyle(Color.smallPrint)
            }
        }
    }

    private var isBlocked: Bool {
        ModerationLogic.blockedPerson(
            in: chat, currentUid: appSession.auth.userId, blockedUids: appSession.blockedUids
        ) != nil
    }

    private func footer(uid: String) -> String {
        switch ChatDisplayName.source(for: uid, in: chat, profile: appSession.profile(for: uid)) {
        case .thisChat: return "Your name in this chat only."
        case .everyChat: return "Using your Display Name from Settings."
        case .profileName: return "Using your regular name."
        }
    }
}

/// Sets or clears the user's own name in one chat.
private struct ChatDisplayNameView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    /// Kept live by the chat's info.
    let chat: Chat
    let uid: String

    @State private var entry = ""
    @State private var hasLoaded = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                TextField("Display Name (optional)", text: $entry)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit { if hasChanges { save(entry) } }
                    .onChange(of: entry) { _, new in
                        let limited = ChatDisplayName.limited(new)
                        if limited != new { entry = limited }
                    }
                    .accessibilityIdentifier("chatDisplayNameField")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Everyone in this chat sees this name for you, only in this chat. Leave it blank to use “\(fallbackName)”.")
                        .foregroundStyle(Color.smallPrint)
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            if saved != nil {
                Section {
                    Button("Remove Display Name", role: .destructive) { save("") }
                }
            }
        }
        .disabled(isSaving)
        .appScreenBackground(grouped: true)
        .navigationTitle("Display Name")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView()
                } else {
                    Button("Save") { save(entry) }
                        .disabled(!hasChanges)
                }
            }
        }
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            entry = saved ?? ""
        }
    }

    private var saved: String? {
        ChatDisplayName.clean(chat.memberDisplayNames[uid])
    }

    private var hasChanges: Bool {
        ChatDisplayName.clean(entry) != saved
    }

    /// The name shown without one for this chat.
    private var fallbackName: String {
        ChatDisplayName.name(for: uid, in: nil, profile: appSession.profile(for: uid)) ?? "your regular name"
    }

    private func save(_ name: String) {
        guard !isSaving else { return }
        errorMessage = nil
        isSaving = true
        let chatId = chat.id
        Task {
            do {
                try await ChatRepository().setDisplayName(chatId: chatId, uid: uid, name: ChatDisplayName.clean(name))
                dismiss()
            } catch {
                errorMessage = "Couldn't save your Display Name. \(error.localizedDescription)"
            }
            isSaving = false
        }
    }
}
