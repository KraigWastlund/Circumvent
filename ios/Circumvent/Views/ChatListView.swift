import SwiftUI

struct ChatListView: View {
    @Environment(AppSession.self) private var appSession
    @State private var showNewChat = false
    @State private var showSettings = false
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if appSession.chatList.isEmpty {
                    // ContentUnavailableView isn't scrollable, so wrap it in a
                    // ScrollView to make pull to refresh work on the empty screen.
                    ScrollView {
                        emptyState
                            .containerRelativeFrame([.horizontal, .vertical])
                    }
                    .scrollBounceBehavior(.always)
                    .refreshable {
                        await refreshKeepingSpinnerVisible()
                    }
                } else {
                    List(appSession.chatList) { chat in
                        NavigationLink(value: chat.id) {
                            ChatRowView(chat: chat)
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await refreshKeepingSpinnerVisible()
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if appSession.chatListError != nil {
                            chatListErrorBanner
                        }
                    }
                }
            }
            .navigationTitle("Chats")
            .navigationDestination(for: String.self) { chatId in
                ChatThreadView(chatId: chatId)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showNewChat = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                }
            }
            .sheet(isPresented: $showNewChat) {
                NewChatView { chat in
                    showNewChat = false
                    path.append(chat.id)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .alert("Profile photo", isPresented: Binding(
                get: { appSession.profilePhotoError != nil && !showSettings },
                set: { if !$0 { appSession.profilePhotoError = nil } }
            )) {
                Button("OK", role: .cancel) { appSession.profilePhotoError = nil }
            } message: {
                Text(appSession.profilePhotoError ?? "")
            }
            .onChange(of: appSession.pendingChatId) { _, chatId in
                openPendingChat(chatId)
            }
            .onAppear {
                openPendingChat(appSession.pendingChatId)
            }
        }
    }

    /// Pull to refresh can finish almost instantly, which makes the spinner
    /// flash too briefly to notice. Keep it up for at least half a second;
    /// if the refresh itself takes longer, add nothing extra.
    private func refreshKeepingSpinnerVisible() async {
        let minimumSpinnerTime: Duration = .milliseconds(500)
        let clock = ContinuousClock()
        let start = clock.now
        await appSession.refreshChatList()
        let remaining = minimumSpinnerTime - (clock.now - start)
        if remaining > .zero {
            // If SwiftUI cancels the refresh task, the sleep throws right away
            // and we return, so nothing is left waiting.
            try? await Task.sleep(for: remaining)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if let error = appSession.chatListError {
            ContentUnavailableView {
                Label("Couldn't load chats", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Pull down to try again. The app will also keep retrying on its own.\n\n\(error)")
            } actions: {
                Button("Try Again") {
                    Task { await appSession.refreshChatList() }
                }
                .buttonStyle(.bordered)
            }
        } else if !appSession.chatListLoaded {
            ProgressView("Loading chats…")
        } else {
            ContentUnavailableView(
                "No chats yet",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("Start a conversation with a family member's phone number.")
            )
        }
    }

    private var chatListErrorBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text("Couldn't refresh chats. Retrying…")
                .font(.footnote)
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func openPendingChat(_ chatId: String?) {
        guard let chatId, !chatId.isEmpty else { return }
        if path.last != chatId {
            path.append(chatId)
        }
        _ = appSession.consumePendingChatId()
    }
}

struct ChatRowView: View {
    @Environment(AppSession.self) private var appSession
    let chat: Chat

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(
                name: appSession.title(for: chat),
                colorHex: otherMember?.avatarColor ?? AvatarPalette.colors[0],
                photoURL: otherMember?.photoURL,
                size: 44
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(appSession.title(for: chat))
                        .font(isUnread ? .headline.weight(.semibold) : .headline)
                    if chat.isMuted(by: appSession.auth.userId ?? "") {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(RelativeTimestamp.string(from: chat.lastMessageAt ?? chat.updatedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text(chat.lastMessageText?.isEmpty == false ? chat.lastMessageText! : "No messages yet")
                        .font(.subheadline)
                        .foregroundStyle(isUnread ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer()
                    if isUnread {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 10, height: 10)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var isUnread: Bool {
        ReadReceiptLogic.isUnread(chat: chat, currentUid: appSession.auth.userId ?? "")
    }

    /// The other person's public card in a 1:1 chat; group rows keep initials.
    private var otherMember: PublicProfile? {
        guard !chat.isGroup,
              let other = ChatIdentity.otherMemberId(in: chat, currentUid: appSession.auth.userId ?? "") else {
            return nil
        }
        return appSession.profile(for: other)
    }
}
