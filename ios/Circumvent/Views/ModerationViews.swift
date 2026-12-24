import SwiftUI

/// Sends a report about a person or one of their messages.
struct ReportView: View {
    @Environment(\.dismiss) private var dismiss
    let target: ReportTarget

    @State private var reason: ReportReason?
    @State private var note = ""
    @State private var isSending = false
    @State private var isSent = false
    @State private var errorMessage: String?

    private let moderation = ModerationRepository()

    var body: some View {
        NavigationStack {
            Form {
                Section("Why are you reporting this?") {
                    ForEach(ReportReason.allCases) { option in
                        Button {
                            reason = option
                        } label: {
                            HStack {
                                Text(option.title).foregroundStyle(Color.primary)
                                Spacer()
                                if reason == option {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .accessibilityAddTraits(reason == option ? .isSelected : [])
                    }
                }
                Section {
                    TextField("Details (optional)", text: $note, axis: .vertical)
                        .lineLimit(3...8)
                } footer: {
                    Text(target.messageId == nil
                         ? "Your name and \(target.name)'s name and phone number are sent to the Yak Yak team. \(target.name) isn't told."
                         : "This message, your name, and \(target.name)'s name and phone number are sent to the Yak Yak team. \(target.name) isn't told.")
                        .foregroundStyle(Color.smallPrint)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .disabled(isSending)
            .appScreenBackground(grouped: true)
            .navigationTitle(target.messageId == nil ? "Report \(target.name)" : "Report message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                    } else {
                        Button("Send", action: send).disabled(reason == nil)
                    }
                }
            }
            .alert("Report sent", isPresented: $isSent) {
                Button("OK") { dismiss() }
            } message: {
                Text("Thank you. We'll look at it. You can also block \(target.name) from the chat's Info screen.")
            }
        }
        .interactiveDismissDisabled(isSending)
    }

    private func send() {
        guard let reason else { return }
        errorMessage = nil
        isSending = true
        Task {
            do {
                try await moderation.report(target, reason: reason, note: note)
                isSent = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isSending = false
        }
    }
}

/// Settings > Blocked People.
struct BlockedPeopleView: View {
    @Environment(AppSession.self) private var appSession
    @State private var workingUid: String?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            ForEach(appSession.blockedUids, id: \.self) { uid in
                let profile = appSession.profile(for: uid)
                HStack(spacing: 12) {
                    AvatarView(
                        name: profile?.displayName ?? "Member",
                        colorHex: profile?.avatarColor ?? AvatarPalette.colors[0],
                        photoURL: profile?.photoURL,
                        size: 32
                    )
                    Text(profile?.displayName ?? "Unknown person")
                    Spacer()
                    if workingUid == uid {
                        ProgressView()
                    } else {
                        Button("Unblock") { unblock(uid) }
                            .buttonStyle(.bordered)
                            .disabled(workingUid != nil)
                            .accessibilityLabel("Unblock \(profile?.displayName ?? "this person")")
                    }
                }
            }
        }
        .overlay {
            if appSession.blockedUids.isEmpty {
                ContentUnavailableView(
                    "No one is blocked",
                    systemImage: "hand.raised",
                    description: Text("To block someone, open a chat with them, tap Info, then tap the button next to their name.")
                )
            }
        }
        .appScreenBackground(grouped: true)
        .navigationTitle("Blocked People")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func unblock(_ uid: String) {
        errorMessage = nil
        workingUid = uid
        Task {
            do {
                try await appSession.setBlocked(false, uid: uid)
            } catch {
                errorMessage = error.localizedDescription
            }
            workingUid = nil
        }
    }
}

/// Takes the place of the message box in a 1:1 chat with someone you blocked.
struct BlockedChatBar: View {
    let name: String
    let onUnblock: () async -> Void
    @State private var isWorking = false

    var body: some View {
        VStack(spacing: 8) {
            Text("You blocked \(name). Neither of you can send messages here.")
                .font(.footnote)
                .foregroundStyle(Color.smallPrint)
                .multilineTextAlignment(.center)
            Button("Unblock") {
                isWorking = true
                Task {
                    await onUnblock()
                    isWorking = false
                }
            }
            .buttonStyle(.bordered)
            .disabled(isWorking)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
    }
}

/// Someone waiting for a confirmation, such as "Block?".
struct MemberTarget {
    var uid: String
    var name: String
}

extension View {
    /// Asks before blocking someone, and explains what it does.
    func blockConfirmation(_ target: Binding<MemberTarget?>, onBlock: @escaping (String) -> Void) -> some View {
        confirmationDialog(
            "Block \(target.wrappedValue?.name ?? "this person")?",
            isPresented: Binding(
                get: { target.wrappedValue != nil },
                set: { if !$0 { target.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            presenting: target.wrappedValue
        ) { member in
            Button("Block", role: .destructive) { onBlock(member.uid) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They can't message you one-on-one or invite you to a group. You'll still see each other in groups you share. They aren't told.")
        }
    }
}
