import MessageUI
import SwiftUI

struct NewChatView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    var onCreated: (Chat) -> Void

    @State private var phoneInput = ""
    @State private var groupName = ""
    @State private var people = NewChatPeople()
    @State private var invited: Set<Invitee.ID> = []
    @State private var composingInvite: Invitee?
    @State private var contactPicker = ContactPicker()
    @State private var errorMessage: String?
    @State private var isWorking = false

    private let users = UserRepository()
    private let chats = ChatRepository()

    var body: some View {
        NavigationStack {
            Form {
                Section("Add people") {
                    Button {
                        contactPicker.present { addContacts($0) }
                    } label: {
                        Label("Choose from Contacts", systemImage: "person.crop.circle.badge.plus")
                    }
                    .disabled(isWorking)
                    HStack {
                        TextField("Phone number", text: $phoneInput)
                            .keyboardType(.phonePad)
                            .onChange(of: phoneInput) { _, newValue in
                                if !newValue.hasPrefix("+") {
                                    phoneInput = PhoneNumberNormalizer.formatForDisplay(newValue)
                                }
                            }
                        Button("Add") { addTypedNumber() }
                            .disabled(isWorking || phoneInput.isEmpty)
                    }
                    ForEach(people.recipients, id: \.uid) { recipient in
                        HStack {
                            Text(recipient.displayName)
                            Spacer()
                            Text(PhoneNumberNormalizer.prettyE164(recipient.e164))
                                .foregroundStyle(Color.smallPrint)
                        }
                    }
                    .onDelete { indexSet in
                        people.recipients.remove(atOffsets: indexSet)
                    }
                    .deleteDisabled(isWorking)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }

                if !people.invitees.isEmpty {
                    Section {
                        ForEach(people.invitees) { invitee in
                            inviteRow(invitee)
                        }
                        .onDelete { indexSet in
                            people.invitees.remove(atOffsets: indexSet)
                        }
                        .deleteDisabled(isWorking)
                    } header: {
                        Text("Not on Yak Yak yet")
                    } footer: {
                        Text("They won't be in this chat. You can invite them to a group after they join.")
                            .foregroundStyle(Color.smallPrint)
                    }
                }

                Section {
                    TextField("Group name (optional)", text: $groupName)
                } header: {
                    Text("Group name")
                } footer: {
                    Text(people.recipients.count > 1
                         ? "Leave blank to name the group after its members. People join when they accept your invite."
                         : "Leave blank for a one-on-one chat, or add a name to start a group. People join a group when they accept your invite.")
                        .foregroundStyle(Color.smallPrint)
                }
            }
            .appScreenBackground(grouped: true)
            .navigationTitle("New chat")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { start() }
                        .disabled(isWorking || (people.recipients.isEmpty && !hasTypedNumber))
                }
            }
            .sheet(item: $composingInvite) { invitee in
                InviteMessageComposer(invitee: invitee) { sent in
                    if sent { invited.insert(invitee.id) }
                    composingInvite = nil
                }
                .ignoresSafeArea()
            }
        }
    }

    @ViewBuilder
    private func inviteRow(_ invitee: Invitee) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(invitee.label)
                if invitee.name != nil {
                    Text(PhoneNumberNormalizer.prettyE164(invitee.e164))
                        .font(.subheadline)
                        .foregroundStyle(Color.smallPrint)
                }
            }
            Spacer()
            if invited.contains(invitee.id) {
                Text("Invited").foregroundStyle(Color.smallPrint)
            } else if MFMessageComposeViewController.canSendText() {
                Button("Invite") { composingInvite = invitee }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Invite \(invitee.label)")
            } else {
                // No Messages here (some iPads): offer the same text through the share sheet.
                ShareLink("Invite", item: InviteMessage.text())
                    .labelStyle(.titleOnly)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Invite \(invitee.label)")
            }
        }
    }

    private var hasTypedNumber: Bool {
        PhoneNumberNormalizer.normalize(phoneInput) != nil
    }

    private func addTypedNumber() {
        isWorking = true
        Task {
            _ = await lookUpTypedNumber()
            isWorking = false
        }
    }

    /// Starts the chat. A number still in the field is added first, so it doesn't need its own tap on Add.
    private func start() {
        isWorking = true
        Task {
            if phoneInput.isEmpty {
                await createChat()
            } else if await lookUpTypedNumber() {
                await createChat()
            }
            isWorking = false
        }
    }

    private func addContacts(_ picks: [ContactPick]) {
        errorMessage = nil
        isWorking = true
        Task {
            var updated = people
            errorMessage = await updated.add(picks: picks, ownPhone: appSession.auth.phoneNumber) {
                try await users.lookupPhone($0)
            }
            people = updated
            isWorking = false
        }
    }

    /// Adds the typed number to the chat, or to the invites. True when the person can be in the chat.
    private func lookUpTypedNumber() async -> Bool {
        errorMessage = nil
        guard let e164 = PhoneNumberNormalizer.normalize(phoneInput) else {
            errorMessage = "Enter a valid phone number."
            return false
        }
        if e164 == appSession.auth.phoneNumber {
            errorMessage = "That's your own number."
            return false
        }
        do {
            let lookup = try await users.lookupPhone(e164)
            if let lookup {
                people.add(lookup)
            } else {
                people.add(Invitee(name: nil, e164: e164))
            }
            phoneInput = ""
            return lookup != nil
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func createChat() async {
        guard let uid = appSession.auth.userId else { return }
        errorMessage = nil
        guard people.recipients.count < NewChatPeople.maxMembers else {
            errorMessage = "A chat can have up to \(NewChatPeople.maxMembers) people, including you. Swipe left on a name to remove it."
            return
        }
        do {
            let chat = try await chats.openOrCreateChat(
                currentUid: uid,
                recipients: people.recipients,
                groupTitle: groupName,
                currentDisplayName: appSession.profile?.displayName
            )
            onCreated(chat)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
