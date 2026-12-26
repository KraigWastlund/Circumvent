import SwiftUI

struct WatchChatsView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.path) {
            content
                .navigationTitle("Yak Yak")
                .navigationDestination(for: String.self) { WatchThreadView(chatId: $0) }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.refresh() }
        }
        .onChange(of: store.path.isEmpty) { _, isListShown in
            if isListShown { store.refresh() }
        }
        .alert(
            store.errorMessage ?? "",
            isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.inbox.snapshot == nil {
            ContentUnavailableView(
                "Open Yak Yak on Your iPhone", systemImage: "iphone",
                description: Text("Your chats show up here once your iPhone is nearby.")
            )
        } else if store.inbox.uid == nil {
            ContentUnavailableView(
                "Not Signed In", systemImage: "person.crop.circle",
                description: Text("Sign in to Yak Yak on your iPhone.")
            )
        } else if store.inbox.chats.isEmpty {
            ContentUnavailableView(
                "No Chats", systemImage: "bubble.left.and.bubble.right",
                description: Text("Start one in Yak Yak on your iPhone.")
            )
        } else {
            List {
                if !store.isReachable { WatchOfflineNote() }
                ForEach(store.inbox.chats) { chat in
                    NavigationLink(value: chat.id) { WatchChatRow(chat: chat) }
                }
            }
        }
    }
}

struct WatchOfflineNote: View {
    var body: some View {
        Label("iPhone not connected", systemImage: "iphone.slash")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .listRowBackground(Color.clear)
    }
}

private struct WatchChatRow: View {
    let chat: WatchChat

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            WatchInitials(text: chat.initials, colorHex: chat.colorHex, isGroup: chat.isGroup)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(chat.title)
                        .font(.headline)
                        .lineLimit(1)
                    if chat.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Muted")
                    }
                    Spacer(minLength: 0)
                    if chat.isUnread {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 10, height: 10)
                            .accessibilityElement()
                            .accessibilityLabel("Unread")
                    }
                }
                Text(chat.preview)
                    .font(.caption)
                    .foregroundStyle(chat.isUnread ? .primary : .secondary)
                    .lineLimit(2)
                Text(RelativeTimestamp.string(from: chat.date))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct WatchInitials: View {
    let text: String
    let colorHex: String
    var isGroup = false
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle().fill(Color(watchHex: colorHex) ?? .gray)
            if isGroup {
                Image(systemName: "person.2.fill").font(.system(size: size * 0.4))
            } else {
                Text(text).font(.system(size: size * 0.4, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension Color {
    /// `#RRGGBB`.
    init?(watchHex hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            red: Double(value >> 16) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255
        )
    }

    /// Text on the accent color, where white is hard to read.
    static let onWatchAccent = Color(red: 20 / 255, green: 21 / 255, blue: 24 / 255)
}
