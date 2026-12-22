import SwiftUI

struct ChatInfoView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    @State var chat: Chat
    /// The chat's shared style, kept live by the thread's chat listener (unlike `chat`,
    /// which is a copy from when this screen opened).
    let sharedThreadStyle: ThreadStyle?
    @State private var title: String = ""
    @State private var phoneInput = ""
    @State private var errorMessage: String?
    @State private var isWorking = false
    /// Style this device saved before styles were shared; shown until a shared one is set.
    @State private var localThreadStyle: ThreadStyle?

    private let users = UserRepository()
    private let chats = ChatRepository()

    var body: some View {
        NavigationStack {
            List {
                if chat.isGroup {
                    Section("Group name") {
                        TextField("Group name (optional)", text: $title)
                        Button("Save name") { rename() }
                            .disabled(isWorking)
                    }
                }

                Section {
                    Toggle("Mute notifications", isOn: Binding(
                        get: { chat.isMuted(by: appSession.auth.userId ?? "") },
                        set: { muted in
                            guard let uid = appSession.auth.userId else { return }
                            chat.mutedBy[uid] = muted
                            Task {
                                do {
                                    try await chats.setMuted(chatId: chat.id, uid: uid, muted: muted)
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        }
                    ))
                }

                ThreadStylePickerSection(selection: Binding(
                    get: { ThreadStyle.resolved(shared: sharedThreadStyle, local: localThreadStyle) },
                    set: { setThreadStyle($0) }
                ))

                Section("Members") {
                    ForEach(chat.memberIds, id: \.self) { uid in
                        HStack {
                            AvatarView(
                                name: appSession.profile(for: uid)?.displayName ?? "Member",
                                colorHex: appSession.profile(for: uid)?.avatarColor ?? AvatarPalette.colors[0],
                                photoURL: appSession.profile(for: uid)?.photoURL,
                                size: 32
                            )
                            VStack(alignment: .leading) {
                                Text(appSession.profile(for: uid)?.displayName ?? "Family member")
                                if let phone = chat.memberPhones[uid] {
                                    Text(PhoneNumberNormalizer.prettyE164(phone))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if chat.isGroup {
                    Section("Add member") {
                        TextField("Phone number", text: $phoneInput)
                            .keyboardType(.phonePad)
                        Button("Add by phone number") { addMember() }
                            .disabled(isWorking)
                    }
                    Section {
                        Button("Leave group", role: .destructive) { leave() }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(chat.isGroup ? "Group info" : "Chat info")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                title = chat.title ?? ""
                localThreadStyle = ThreadStyleStore.load(chatId: chat.id, uid: appSession.auth.userId)
                Task { await appSession.prefetchProfiles(for: [chat]) }
            }
        }
    }

    /// Compares with the shared style, not the shown one, so tapping the checked row still
    /// shares a style that only this device had. The chat listener shows the pending write
    /// right away and reverts it if the server rejects it.
    private func setThreadStyle(_ style: ThreadStyle) {
        guard style != sharedThreadStyle else { return }
        errorMessage = nil
        Task {
            do {
                try await chats.setThreadStyle(chatId: chat.id, style: style)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func rename() {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                let saved = try await chats.renameGroup(
                    chatId: chat.id,
                    title: title,
                    memberNames: ChatIdentity.memberNamesForDefaultTitle(
                        in: chat,
                        profiles: appSession.publicProfiles
                    )
                )
                chat.title = saved
                title = saved
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func addMember() {
        errorMessage = nil
        guard let e164 = PhoneNumberNormalizer.normalize(phoneInput) else {
            errorMessage = "Enter a valid phone number."
            return
        }
        isWorking = true
        Task {
            do {
                guard let lookup = try await users.lookupPhone(e164) else {
                    errorMessage = UserRepositoryError.notRegistered(e164).localizedDescription
                    isWorking = false
                    return
                }
                try await chats.addMember(chat: chat, lookup: lookup)
                if !chat.memberIds.contains(lookup.uid) {
                    chat.memberIds.append(lookup.uid)
                    chat.memberPhones[lookup.uid] = lookup.e164
                }
                phoneInput = ""
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func leave() {
        guard let uid = appSession.auth.userId else { return }
        isWorking = true
        Task {
            do {
                try await chats.leaveGroup(chat: chat, uid: uid)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
