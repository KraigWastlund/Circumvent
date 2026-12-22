import SwiftUI

struct NewChatView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    var onCreated: (Chat) -> Void

    @State private var phoneInput = ""
    @State private var groupName = ""
    @State private var recipients: [PhoneLookup] = []
    @State private var errorMessage: String?
    @State private var isWorking = false

    private let users = UserRepository()
    private let chats = ChatRepository()

    var body: some View {
        NavigationStack {
            Form {
                Section("Add by phone number") {
                    HStack {
                        TextField("Phone number", text: $phoneInput)
                            .keyboardType(.phonePad)
                            .onChange(of: phoneInput) { _, newValue in
                                if !newValue.hasPrefix("+") {
                                    phoneInput = PhoneNumberNormalizer.formatForDisplay(newValue)
                                }
                            }
                        Button("Add") { lookupPhone() }
                            .disabled(isWorking)
                    }
                    ForEach(recipients, id: \.uid) { recipient in
                        HStack {
                            Text(recipient.displayName)
                            Spacer()
                            Text(PhoneNumberNormalizer.prettyE164(recipient.e164))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { indexSet in
                        recipients.remove(atOffsets: indexSet)
                    }
                }

                if recipients.count > 1 || !groupName.isEmpty {
                    Section("Group name") {
                        TextField("Optional for 1:1, required only if you want a named group", text: $groupName)
                    }
                } else {
                    Section("Group name") {
                        TextField("Name this chat to make it a group", text: $groupName)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("New chat")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { createChat() }
                        .disabled(isWorking || recipients.isEmpty)
                }
            }
        }
    }

    private func lookupPhone() {
        errorMessage = nil
        guard let e164 = PhoneNumberNormalizer.normalize(phoneInput) else {
            errorMessage = "Enter a valid phone number."
            return
        }
        if e164 == appSession.auth.phoneNumber {
            errorMessage = "That's your own number."
            return
        }
        isWorking = true
        Task {
            do {
                if let lookup = try await users.lookupPhone(e164) {
                    if !recipients.contains(where: { $0.uid == lookup.uid }) {
                        recipients.append(lookup)
                    }
                    phoneInput = ""
                } else {
                    errorMessage = UserRepositoryError.notRegistered(e164).localizedDescription
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func createChat() {
        guard let uid = appSession.auth.userId, let phone = appSession.auth.phoneNumber else { return }
        isWorking = true
        errorMessage = nil
        Task {
            do {
                let chat = try await chats.openOrCreateChat(
                    currentUid: uid,
                    currentPhone: phone,
                    recipients: recipients,
                    groupTitle: groupName
                )
                onCreated(chat)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
