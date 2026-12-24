import MessageUI
import SwiftUI

/// Group info "Invite someone": picks people with the system contact picker. Those on Yak Yak get
/// a group invite; the others can be sent a message about Yak Yak.
struct ContactInviteSection: View {
    @Binding var contacts: ContactInvites
    let isWorking: Bool
    /// Members and open invites fill the group.
    let isFull: Bool
    let onPick: ([ContactPick]) -> Void
    let onMessage: (Invitee) -> Void

    @State private var contactPicker = ContactPicker()

    var body: some View {
        Section {
            Button {
                contactPicker.present(onPick: onPick)
            } label: {
                HStack {
                    Label("Choose from Contacts", systemImage: "person.crop.circle.badge.plus")
                    if isWorking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isWorking || isFull)
            if let status = contacts.status {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(Color.smallPrint)
            }
            if let error = contacts.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Invite someone")
        } footer: {
            Text(isFull
                 ? "This group is full (\(NewChatPeople.maxMembers) people, counting open invites)."
                 : "People join when they accept your invite.")
                .foregroundStyle(Color.smallPrint)
        }

        if !contacts.invitees.isEmpty {
            Section {
                ForEach(contacts.invitees) { invitee in
                    HStack {
                        Text(invitee.label)
                        Spacer()
                        InviteMessageButton(
                            title: "Message",
                            sentTitle: "Messaged",
                            invitee: invitee,
                            isSent: contacts.messaged.contains(invitee.id),
                            onCompose: { onMessage(invitee) }
                        )
                    }
                }
                .onDelete { contacts.invitees.remove(atOffsets: $0) }
                .deleteDisabled(isWorking)
            } header: {
                Text("Not on Yak Yak yet")
            } footer: {
                Text("Send them a message about Yak Yak. You can invite them to this group after they join.")
                    .foregroundStyle(Color.smallPrint)
            }
            .disabled(isWorking)
        }
    }
}

/// Offers the ready-made invitation to Yak Yak to someone who isn't on it.
struct InviteMessageButton: View {
    let title: String
    let sentTitle: String
    let invitee: Invitee
    let isSent: Bool
    /// Opens `InviteMessageComposer`.
    let onCompose: () -> Void

    var body: some View {
        if isSent {
            Text(sentTitle).foregroundStyle(Color.smallPrint)
        } else if MFMessageComposeViewController.canSendText() {
            Button(title, action: onCompose)
                .buttonStyle(.borderless)
                .accessibilityLabel("\(title) \(invitee.label)")
        } else {
            // No Messages here (some iPads): offer the same text through the share sheet.
            ShareLink(title, item: InviteMessage.text())
                .labelStyle(.titleOnly)
                .buttonStyle(.borderless)
                .accessibilityLabel("\(title) \(invitee.label)")
        }
    }
}
