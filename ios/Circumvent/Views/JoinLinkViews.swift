import SwiftUI

/// Group info: make, share and turn off the group's join link and QR code.
struct JoinLinkSection: View {
    let chatId: String
    let groupTitle: String?
    /// Nil while the link is off.
    let code: String?

    @State private var isWorking = false
    @State private var confirmTurnOff = false
    @State private var errorText: String?

    private let directory = MemberDirectoryRepository()

    var body: some View {
        Section {
            if let url = code.flatMap(JoinLink.url(code:)) {
                QRCodeImage(url: url)
                    .frame(maxWidth: .infinity)
                ShareLink(item: url, message: Text(JoinLink.shareText(groupTitle: groupTitle))) {
                    Label("Share Link", systemImage: "square.and.arrow.up")
                }
                Button("Turn Off Link", role: .destructive) { confirmTurnOff = true }
                    .disabled(isWorking)
                    .confirmationDialog("Turn off this link?", isPresented: $confirmTurnOff, titleVisibility: .visible) {
                        Button("Turn Off", role: .destructive) { setLink(enabled: false) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The link and QR code stop working for good. You can make a new one any time.")
                    }
            } else {
                Button { setLink(enabled: true) } label: {
                    HStack {
                        Label("Create Link and QR Code", systemImage: "qrcode")
                        if isWorking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isWorking)
            }
        } header: {
            Text("Invite link")
        } footer: {
            if let errorText {
                Text(errorText).foregroundStyle(.red)
            } else {
                Text("Anyone with the link can ask to join. They get in when someone in the group approves them. Phone numbers aren't shown.")
                    .foregroundStyle(Color.smallPrint)
            }
        }
    }

    /// The chat info screen's listener shows the result.
    private func setLink(enabled: Bool) {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        Task {
            do {
                try await directory.setJoinLink(chatId: chatId, enabled: enabled)
            } catch {
                errorText = error.localizedDescription
            }
            isWorking = false
        }
    }
}

private struct QRCodeImage: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: 200, height: 200)
        // Cameras need the light border, also in dark mode.
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .padding(.vertical, 6)
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("QR code of the invite link")
        .task(id: url) { image = JoinLink.qrCode(for: url) }
    }
}

/// Group info: someone who asked to join, with Approve and Decline.
struct JoinRequestRow<Person: View>: View {
    let chatId: String
    let uid: String
    let name: String
    @ViewBuilder let person: Person

    @State private var isAnswering = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            person
            HStack(spacing: 12) {
                Button("Approve") { answer(accept: true) }
                    .buttonStyle(.borderedProminent)
                    .tint(.accentFill)
                    .accessibilityLabel("Approve \(name)")
                Button("Decline") { answer(accept: false) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Decline \(name)")
                if isAnswering { ProgressView() }
            }
            .disabled(isAnswering)
            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 6)
    }

    /// The listener removes the row.
    private func answer(accept: Bool) {
        guard !isAnswering else { return }
        isAnswering = true
        errorText = nil
        Task {
            do {
                try await MemberDirectoryRepository().answerJoinRequest(chatId: chatId, uid: uid, accept: accept)
            } catch {
                errorText = error.localizedDescription
            }
            isAnswering = false
        }
    }
}

/// Above the messages while someone waits for an answer. Opens group info.
struct JoinRequestsBar: View {
    let names: [String]
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: "person.badge.plus")
                Text(JoinRequests.summary(names: names))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Review").fontWeight(.semibold)
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Opened from a join link: shows the group's name and lets the person ask to join.
struct JoinGroupView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    let code: String

    @State private var info: JoinLinkInfo?
    @State private var isWorking = false
    @State private var errorText: String?

    private let directory = MemberDirectoryRepository()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "person.3.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    if let info {
                        Text(info.status == .open ? "Join \(info.groupName)?" : info.groupName)
                            .font(.title2.bold())
                        Text(info.message)
                            .foregroundStyle(Color.smallPrint)
                    }
                    if let errorText {
                        Text(errorText).foregroundStyle(.red)
                    }
                    if isWorking {
                        ProgressView()
                    } else {
                        actionButton
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(24)
            }
            .navigationTitle("Join a Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: code) { await load { try await directory.openJoinLink(code: code) } }
    }

    @ViewBuilder
    private var actionButton: some View {
        if let info {
            if info.status == .open {
                Button("Ask to Join") {
                    Task { await load { try await directory.requestToJoin(code: code) } }
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentFill)
            } else if let chatId = info.chatId {
                Button("Open Chat") {
                    dismiss()
                    appSession.pendingChatId = chatId
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentFill)
            }
        } else if errorText != nil {
            Button("Try Again") {
                Task { await load { try await directory.openJoinLink(code: code) } }
            }
            .buttonStyle(.bordered)
        }
    }

    private func load(_ operation: () async throws -> JoinLinkInfo) async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        do {
            info = try await operation()
        } catch {
            errorText = error.localizedDescription
        }
        isWorking = false
    }
}
