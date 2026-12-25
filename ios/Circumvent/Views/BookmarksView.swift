import SwiftUI

/// The person's bookmarked messages from all chats, newest bookmark first.
struct BookmarksView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dismiss) private var dismiss
    let onOpen: (MessageBookmark) -> Void

    @State private var originals = QuotedOriginals()
    @State private var errorText: String?
    private let repository = ChatRepository()

    private var bookmarks: [MessageBookmark] {
        MessageBookmarks.shown(appSession.bookmarks, chatIds: Set(appSession.chatList.map(\.id)))
    }

    var body: some View {
        let bookmarks = bookmarks
        NavigationStack {
            Group {
                if bookmarks.isEmpty {
                    ContentUnavailableView(
                        "No bookmarks yet",
                        systemImage: "bookmark",
                        description: Text("Press and hold a message and tap Bookmark to come back to it later. Only you can see your bookmarks.")
                    )
                } else {
                    List(bookmarks) { bookmark in
                        row(bookmark)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onChange(of: bookmarks, initial: true) { _, bookmarks in watch(bookmarks) }
        .onDisappear { originals.stop() }
        .alert("Bookmarks", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private func row(_ bookmark: MessageBookmark) -> some View {
        let message = originals.messages[bookmark.id]
        return HStack(spacing: 8) {
            Button { onOpen(bookmark) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(chatTitle(of: bookmark))
                            .font(.headline.weight(.medium))
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        if let message {
                            Text(RelativeTimestamp.string(from: message.createdAt))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    ReplyQuoteContent(quote: quote(of: bookmark, message: message), lineLimit: 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(originals.missingIds.contains(bookmark.id) || message?.isDeleted == true)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(accessibilityLabel(of: bookmark, message: message))
            .accessibilityHint("Goes to the message")
            .accessibilityAction { onOpen(bookmark) }
            Button { remove(bookmark) } label: {
                Image(systemName: "bookmark.slash")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove Bookmark")
        }
        .swipeActions {
            Button("Remove", systemImage: "bookmark.slash", role: .destructive) { remove(bookmark) }
        }
    }

    private func chatTitle(of bookmark: MessageBookmark) -> String {
        appSession.chatList.first { $0.id == bookmark.chatId }.map(appSession.title(for:)) ?? "Chat"
    }

    private func quote(of bookmark: MessageBookmark, message: Message?) -> ReplyQuote {
        if message == nil, !originals.missingIds.contains(bookmark.id) {
            return ReplyQuote(originalId: bookmark.id, text: MessageReply.loadingLabel)
        }
        let sender = message?.senderId
        let name = sender == appSession.auth.userId
            ? "You" : sender.flatMap { appSession.name(for: $0, inChatId: bookmark.chatId) }
        return MessageReply.quote(
            of: message,
            senderName: name ?? "Family",
            senderColorHex: sender.flatMap { appSession.profile(for: $0)?.avatarColor },
            isHidden: message.map(MessageBookmarks.isHidden) ?? false
        )
    }

    private func accessibilityLabel(of bookmark: MessageBookmark, message: Message?) -> String {
        let quote = quote(of: bookmark, message: message)
        return [chatTitle(of: bookmark), quote.senderName, quote.text].compactMap { $0 }.joined(separator: ", ")
    }

    private func watch(_ bookmarks: [MessageBookmark]) {
        let chatIds = Dictionary(bookmarks.map { ($0.id, $0.chatId) }, uniquingKeysWith: { first, _ in first })
        originals.watch(Set(chatIds.keys)) { [repository] id, onChange in
            guard let chatId = chatIds[id] else { return {} }
            let listener = repository.listenToMessage(chatId: chatId, messageId: id, onChange: onChange)
            return { listener.remove() }
        } onChange: { message in
            Task { await appSession.prefetchProfiles(uids: [message.senderId]) }
        }
    }

    private func remove(_ bookmark: MessageBookmark) {
        Task {
            do {
                try await appSession.setBookmarked(false, messageId: bookmark.id, chatId: bookmark.chatId)
            } catch {
                errorText = "Couldn't remove that bookmark. Please try again."
            }
        }
    }
}
