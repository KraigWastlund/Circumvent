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
                    ContentUnavailableView(
                        "No chats yet",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Start a conversation with a family member's phone number.")
                    )
                } else {
                    List(appSession.chatList) { chat in
                        NavigationLink(value: chat.id) {
                            ChatRowView(chat: chat)
                        }
                    }
                    .listStyle(.plain)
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
                        Image(systemName: "person.crop.circle")
                    }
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
