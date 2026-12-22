import SwiftUI

struct ChatListView: View {
    @Environment(AppSession.self) private var appSession
    @State private var showNewChat = false
    @State private var showSettings = false
    @State private var path: [Chat] = []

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
                        NavigationLink(value: chat) {
                            ChatRowView(chat: chat)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Chats")
            .navigationDestination(for: Chat.self) { chat in
                ChatThreadView(chatId: chat.id)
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
                    path.append(chat)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        }
    }
}

struct ChatRowView: View {
    @Environment(AppSession.self) private var appSession
    let chat: Chat

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(
                name: appSession.title(for: chat),
                colorHex: avatarColor,
                size: 44
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(appSession.title(for: chat))
                        .font(.headline)
                    Spacer()
                    Text(RelativeTimestamp.string(from: chat.lastMessageAt ?? chat.updatedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(chat.lastMessageText?.isEmpty == false ? chat.lastMessageText! : "No messages yet")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    private var avatarColor: String {
        if !chat.isGroup, let other = ChatIdentity.otherMemberId(in: chat, currentUid: appSession.auth.userId ?? "") {
            return appSession.profile(for: other)?.avatarColor ?? AvatarPalette.colors[0]
        }
        return AvatarPalette.colors[0]
    }
}
