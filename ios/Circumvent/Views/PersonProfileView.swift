import SwiftUI

/// Another person's profile, opened from the member list of a chat you share. Never shows their
/// phone number.
struct PersonProfileView: View {
    @Environment(AppSession.self) private var appSession
    let uid: String
    /// The chat it was opened from.
    let chatId: String

    @State private var reportTarget: ReportTarget?
    @State private var blockTarget: MemberTarget?
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    AvatarView(
                        name: chatName ?? "Member",
                        colorHex: profile?.avatarColor ?? AvatarPalette.colors[0],
                        photoURL: profile?.photoURL,
                        size: 112
                    )
                    .accessibilityHidden(true)
                    Text(chatName ?? "Family member")
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                    // Who it really is, when they go by another name in the chat.
                    if let regularName = profile?.displayName, let chatName, regularName != chatName {
                        Text(regularName)
                            .font(.subheadline)
                            .foregroundStyle(Color.smallPrint)
                    }
                    if isBlocked {
                        Text("Blocked")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section {
                soundLinks { .person(uid, $0) }
            } header: {
                Text("Alert sounds in all chats")
            } footer: {
                Text("Played for messages from \(name) in every chat you share. Only you hear them.")
                    .foregroundStyle(Color.smallPrint)
            }

            Section {
                soundLinks { .personInChat(uid, chatId: chatId, $0) }
            } header: {
                Text("Alert sounds in this chat")
            } footer: {
                Text("Used in this chat instead of the sounds above. Muted chats stay silent.")
                    .foregroundStyle(Color.smallPrint)
            }

            Section {
                Button {
                    reportTarget = ReportTarget(chatId: chatId, uid: uid, name: name)
                } label: {
                    Label("Report", systemImage: "exclamationmark.bubble")
                }
                Button(role: isBlocked ? nil : .destructive) {
                    if isBlocked { setBlocked(false) } else { blockTarget = MemberTarget(uid: uid, name: name) }
                } label: {
                    HStack {
                        Label(
                            isBlocked ? "Unblock" : "Block",
                            systemImage: isBlocked ? "hand.raised.slash" : "hand.raised"
                        )
                        if isWorking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isWorking)
            } footer: {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .appScreenBackground(grouped: true)
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .blockConfirmation($blockTarget) { _ in setBlocked(true) }
        .sheet(item: $reportTarget) { ReportView(target: $0) }
        .task { await appSession.prefetchProfiles(uids: [uid]) }
    }

    @ViewBuilder
    private func soundLinks(_ target: (AlertSoundMoment) -> AlertSoundTarget) -> some View {
        AlertSoundLink(target: target(.foreground), title: "While Yak Yak Is Open", systemImage: "speaker.wave.2")
        AlertSoundLink(target: target(.background), title: "Notifications", systemImage: "bell")
    }

    private var profile: PublicProfile? { appSession.profile(for: uid) }
    /// Their name in the chat this was opened from.
    private var chatName: String? { appSession.name(for: uid, inChatId: chatId) }
    private var name: String { chatName ?? "this person" }
    private var isBlocked: Bool { appSession.blockedUids.contains(uid) }

    /// The blocks listener shows the result.
    private func setBlocked(_ blocked: Bool) {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                try await appSession.setBlocked(blocked, uid: uid)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
