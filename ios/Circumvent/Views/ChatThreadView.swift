import SwiftUI
import FirebaseFirestore

struct ChatThreadView: View {
    @Environment(AppSession.self) private var appSession
    let chatId: String

    @State private var chat: Chat?
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var errorMessage: String?
    @State private var showInfo = false
    @State private var chatListener: ListenerRegistration?
    @State private var messageListener: ListenerRegistration?

    private let repository = ChatRepository()

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(messages) { message in
                            MessageBubbleView(
                                message: message,
                                isOutgoing: message.senderId == appSession.auth.userId,
                                senderName: senderName(for: message),
                                showSenderName: chat?.isGroup == true && message.senderId != appSession.auth.userId
                            )
                            .id(message.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField("iMessage", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: Capsule())
                    .lineLimit(1...5)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 30))
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(10)
        }
        .navigationTitle(chat.map { appSession.title(for: $0) } ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Info") { showInfo = true }
            }
        }
        .sheet(isPresented: $showInfo) {
            if let chat {
                ChatInfoView(chat: chat)
            }
        }
        .task {
            startListening()
        }
        .onDisappear {
            chatListener?.remove()
            messageListener?.remove()
        }
    }

    private func senderName(for message: Message) -> String {
        appSession.profile(for: message.senderId)?.displayName ?? "Family"
    }

    private func startListening() {
        chatListener = repository.listenToChat(chatId: chatId) { chat in
            self.chat = chat
            if let chat {
                Task { await appSession.prefetchProfiles(for: [chat]) }
            }
        }
        messageListener = repository.listenToMessages(chatId: chatId) { messages in
            self.messages = messages
        }
    }

    private func send() {
        guard let uid = appSession.auth.userId else { return }
        let text = draft
        draft = ""
        Task {
            do {
                try await repository.sendText(chatId: chatId, senderId: uid, text: text)
            } catch {
                draft = text
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct MessageBubbleView: View {
    let message: Message
    let isOutgoing: Bool
    let senderName: String
    let showSenderName: Bool

    var body: some View {
        HStack {
            if isOutgoing { Spacer(minLength: 48) }
            VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 2) {
                if showSenderName {
                    Text(senderName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                Text(MessageHelpers.previewText(for: message))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(isOutgoing ? .white : .primary)
                    .background(isOutgoing ? Color.accentColor : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text(RelativeTimestamp.messageTime(from: message.createdAt))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if !isOutgoing { Spacer(minLength: 48) }
        }
    }
}
