import SwiftUI

/// Short answers to tap, in a chat and when replying to a notification.
enum QuickReplies {
    static let all = ["👍", "OK", "On my way", "Thanks!", "Yes", "No", "Talk later", "❤️"]
}

struct WatchThreadView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    let chatId: String
    @State private var reactingTo: WatchMessage?

    private static let bottomId = "bottom"

    private var messages: [WatchMessage]? { store.inbox.messages(in: chatId) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 6) {
                    if !store.isReachable { WatchOfflineNote() }
                    list
                    WatchReplyBar { store.send($0, chatId: chatId) }
                        .padding(.top, 4)
                        .id(Self.bottomId)
                }
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages?.last?.id) {
                withAnimation { proxy.scrollTo(Self.bottomId, anchor: .bottom) }
            }
        }
        .navigationTitle(store.inbox.chat(chatId)?.title ?? "Chat")
        // Only with the screen on: being asked for a chat makes the iPhone mark it read.
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await store.follow(chatId: chatId) }
        }
        .sheet(item: $reactingTo) { message in
            WatchReactionPicker(message: message, choices: store.inbox.snapshot?.reactions ?? []) {
                store.react($0, to: message.id, in: chatId)
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        if let messages {
            if messages.isEmpty { note("No messages yet") }
            ForEach(messages) { message in
                WatchMessageRow(message: message, chatId: chatId) {
                    if message.canReact {
                        reactingTo = message
                    } else if message.status == .failed {
                        store.discard(message.id)
                    }
                }
            }
        } else if store.unavailableChatId == chatId {
            note("Your iPhone couldn't load this chat.")
        } else if store.isReachable {
            ProgressView().padding()
        } else {
            note("Messages show up here once your iPhone is nearby.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.vertical)
    }
}

private struct WatchMessageRow: View {
    @Environment(WatchStore.self) private var store
    let message: WatchMessage
    let chatId: String
    let onTap: () -> Void

    var body: some View {
        if message.isSystem {
            Text(message.text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.vertical, 2)
        } else {
            HStack(spacing: 0) {
                if message.isMine { Spacer(minLength: 20) }
                VStack(alignment: message.isMine ? .trailing : .leading, spacing: 2) {
                    if let name = message.senderName {
                        Text(name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Button(action: onTap) { bubble }
                        .buttonStyle(.plain)
                        .accessibilityHint(hint)
                    if !message.reactions.isEmpty { reactions }
                    if let status { Text(status).font(.caption2).foregroundStyle(.secondary) }
                }
                if !message.isMine { Spacer(minLength: 20) }
            }
        }
    }

    @ViewBuilder
    private var bubble: some View {
        if message.hasImage, let data = store.images[message.id], let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 140)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(message.text)
        } else {
            Text(message.text)
                .font(.body)
                .foregroundStyle(message.isMine ? Color.onWatchAccent : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    message.isMine ? Color.accentColor : Color.gray.opacity(0.3),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .task(id: store.isReachable) {
                    if message.hasImage { await store.loadImage(messageId: message.id, chatId: chatId) }
                }
        }
    }

    private var reactions: some View {
        HStack(spacing: 4) {
            ForEach(message.reactions) { reaction in
                Text(verbatim: reaction.count > 1 ? "\(reaction.emoji) \(reaction.count)" : reaction.emoji)
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        reaction.isMine ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.25), in: Capsule()
                    )
            }
        }
    }

    private var status: String? {
        switch message.status {
        case .sending: return "Sending…"
        case .queued: return "Sends when your iPhone is connected"
        case .failed: return "Not sent. Tap to remove."
        case nil: return nil
        }
    }

    private var hint: String {
        if message.canReact { return "Adds a reaction" }
        return message.status == .failed ? "Removes it" : ""
    }
}

/// Dictation, Scribble, emoji and the keyboard come with the system's text input.
private struct WatchReplyBar: View {
    let onSend: (String) -> Void

    var body: some View {
        VStack(spacing: 6) {
            TextFieldLink(prompt: Text("Yak")) {
                Label("Reply", systemImage: "text.bubble.fill")
            } onSubmit: { onSend($0) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(QuickReplies.all, id: \.self) { reply in
                        Button { onSend(reply) } label: {
                            Text(reply)
                                .font(.caption)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.gray.opacity(0.3), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Sends this reply")
                    }
                }
            }
        }
    }
}

private struct WatchReactionPicker: View {
    @Environment(\.dismiss) private var dismiss
    let message: WatchMessage
    let choices: [String]
    let onPick: (String) -> Void

    private var mine: String? { message.reactions.first(where: \.isMine)?.emoji }

    /// The user's own reaction is always there, so it can be taken back.
    private var all: [String] {
        guard let mine, !choices.contains(mine) else { return choices }
        return choices + [mine]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(), count: 3), spacing: 8) {
                ForEach(all, id: \.self) { emoji in
                    Button {
                        onPick(emoji)
                        dismiss()
                    } label: {
                        Text(emoji)
                            .font(.title2)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                emoji == mine ? Color.accentColor.opacity(0.5) : Color.gray.opacity(0.25),
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(emoji == mine ? .isSelected : [])
                }
            }
        }
        .navigationTitle("React")
    }
}
