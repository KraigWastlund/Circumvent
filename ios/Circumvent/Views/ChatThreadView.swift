import SwiftUI
import Combine
import PhotosUI
import FirebaseFirestore

struct ChatThreadView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(MediaOutbox.self) private var mediaOutbox
    let chatId: String

    @State private var chat: Chat?
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var errorMessage: String?
    @State private var showInfo = false
    @State private var chatListener: ListenerRegistration?
    @State private var messageListener: ListenerRegistration?
    @State private var lastTypingPublish: Date?
    @State private var typingNow = Date()
    @State private var reactionTarget: Message?
    @State private var inspector: TapbackAggregate?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var viewerTarget: MediaViewerTarget?
    /// Per-frame scroll bookkeeping. A plain class so scrolling does not re-render the view.
    @State private var autoScroll = ChatAutoScrollTracker()
    @State private var showJumpToLatest = false

    private static let bottomAnchorId = "chat-thread-bottom"
    private static let scrollSpace = "chat-thread-scroll"

    private let repository = ChatRepository()
    private let typingTicker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(messages) { message in
                                MessageBubbleView(
                                    message: message,
                                    isOutgoing: message.senderId == appSession.auth.userId,
                                    senderName: senderName(for: message),
                                    showSenderName: chat?.isGroup == true && message.senderId != appSession.auth.userId,
                                    senderAvatar: senderAvatar(for: message),
                                    statusText: statusText(for: message),
                                    currentUid: appSession.auth.userId ?? "",
                                    names: memberNames,
                                    onLongPress: { reactionTarget = message },
                                    onInspect: { inspector = $0 },
                                    onOpenMedia: { viewerTarget = MediaViewerTarget(message: message) }
                                )
                                .id(message.id)
                            }
                            ForEach(pendingMedia) { item in
                                PendingMediaBubble(
                                    item: item,
                                    onRetry: { mediaOutbox.retry(item.id) },
                                    onDiscard: { mediaOutbox.discard(item.id) }
                                )
                                .id(item.id)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        // Always-present target so "scroll to bottom" includes the padding.
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomAnchorId)
                    }
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named(Self.scrollSpace))
                    } action: { frame in
                        autoScroll.contentFrame = frame
                        updateScrollGeometry(proxy)
                    }
                }
                .coordinateSpace(name: Self.scrollSpace)
                .modifier(InitialBottomScrollAnchor())
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.height
                } action: { height in
                    autoScroll.viewportHeight = height
                    updateScrollGeometry(proxy)
                }
                .modifier(ChatScrollManipulationTracking { manipulating in
                    let shouldScroll = autoScroll.state.setUserManipulating(manipulating)
                    syncJumpToLatest()
                    if shouldScroll { scrollToBottom(proxy) }
                })
                .overlay(alignment: .bottomTrailing) {
                    if showJumpToLatest {
                        Button {
                            autoScroll.state.jumpToLatest()
                            syncJumpToLatest()
                            scrollToBottom(proxy)
                        } label: {
                            Label("New messages", systemImage: "arrow.down")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.regularMaterial, in: Capsule())
                                .shadow(radius: 4)
                        }
                        .buttonStyle(.plain)
                        .padding(12)
                        .transition(.opacity)
                    }
                }
                .onChange(of: messages) { oldValue, newValue in
                    let isNewMessage = newValue.last?.id != oldValue.last?.id
                        && !oldValue.contains(where: { $0.id == newValue.last?.id })
                    contentChanged(proxy, isNewMessage: isNewMessage)
                }
                .onChange(of: messages.count) { _, _ in
                    markRead()
                }
                .onChange(of: pendingMedia) { oldValue, newValue in
                    contentChanged(proxy, isNewMessage: newValue.count > oldValue.count)
                }
                .onChange(of: chat) { _, _ in
                    // Read receipts / delivery status live on the chat document.
                    contentChanged(proxy, isNewMessage: false)
                }
            }

            if let typingText {
                Text(typingText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            }

            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: 10,
                    matching: .any(of: [.images, .videos])
                ) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 22))
                        .frame(width: 32, height: 36)
                }
                .accessibilityLabel("Add photo or video")
                .onChange(of: pickerItems) { _, items in
                    sendPicked(items)
                }
                TextField("iMessage", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: Capsule())
                    .lineLimit(1...5)
                    .onChange(of: draft) { _, value in
                        handleDraftChange(value)
                    }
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
            if let chat, !chat.isGroup {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        AvatarView(
                            name: appSession.title(for: chat),
                            colorHex: otherMember?.avatarColor ?? AvatarPalette.colors[0],
                            photoURL: otherMember?.photoURL,
                            size: 28
                        )
                        Text(appSession.title(for: chat))
                            .font(.headline)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Info") { showInfo = true }
            }
        }
        .sheet(isPresented: $showInfo) {
            if let chat {
                ChatInfoView(chat: chat)
            }
        }
        .overlay {
            if let reactionTarget {
                TapbackPickerOverlay(
                    current: reactionTarget.tapbacks[appSession.auth.userId ?? ""],
                    onPick: { tapback in
                        applyReaction(tapback, to: reactionTarget)
                        self.reactionTarget = nil
                    },
                    onDismiss: { self.reactionTarget = nil }
                )
            }
        }
        .fullScreenCover(item: $viewerTarget) { target in
            MediaViewer(target: target)
        }
        .alert(inspector?.tapback.emoji ?? "Reactions", isPresented: Binding(
            get: { inspector != nil },
            set: { if !$0 { inspector = nil } }
        )) {
            Button("OK", role: .cancel) { inspector = nil }
        } message: {
            Text(TapbackLogic.inspectorText(userIds: inspector?.userIds ?? [], names: memberNames))
        }
        .task {
            startListening()
            markRead()
        }
        .onAppear {
            ActiveChatTracker.shared.viewingChatId = chatId
        }
        .onDisappear {
            chatListener?.remove()
            messageListener?.remove()
            ActiveChatTracker.shared.viewingChatId = nil
            clearTyping()
        }
        .onReceive(typingTicker) { date in
            typingNow = date
        }
    }

    private var memberNames: [String: String] {
        Dictionary(uniqueKeysWithValues: (chat?.memberIds ?? []).map { uid in
            (uid, appSession.profile(for: uid)?.displayName ?? "Family")
        })
    }

    private var typingText: String? {
        guard let chat else { return nil }
        let ids = TypingPresence.activeTypistIds(
            typingAt: chat.typingAt,
            excluding: appSession.auth.userId ?? "",
            now: typingNow
        )
        return TypingPresence.indicatorText(names: ids.map { memberNames[$0] ?? "Someone" })
    }

    private var pendingMedia: [PendingMedia] {
        mediaOutbox.items(for: chatId)
    }

    private func updateScrollGeometry(_ proxy: ScrollViewProxy) {
        let frame = autoScroll.contentFrame
        let viewport = autoScroll.viewportHeight
        guard viewport > 0 else { return }
        let shouldScroll = autoScroll.state.geometryChanged(
            contentHeight: frame.height,
            viewportHeight: viewport,
            distanceFromBottom: frame.maxY - viewport
        )
        syncJumpToLatest()
        if shouldScroll { scrollToBottom(proxy) }
    }

    private func contentChanged(_ proxy: ScrollViewProxy, isNewMessage: Bool) {
        let shouldScroll = autoScroll.state.contentChanged(isNewMessage: isNewMessage)
        syncJumpToLatest()
        if shouldScroll { scrollToBottom(proxy) }
    }

    private func syncJumpToLatest() {
        let shows = autoScroll.state.showsJumpToLatest
        if shows != showJumpToLatest {
            withAnimation(.easeOut(duration: 0.15)) { showJumpToLatest = shows }
        }
    }

    /// Scrolls after the current layout pass so newly added rows are measured first.
    /// Multiple requests in the same run-loop turn collapse into one scroll.
    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        guard !autoScroll.scrollScheduled else { return }
        autoScroll.scrollScheduled = true
        DispatchQueue.main.async {
            autoScroll.scrollScheduled = false
            // The user may have grabbed the list in the meantime.
            guard !autoScroll.state.isUserManipulating else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
            }
        }
    }

    private func sendPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pickerItems = []
        guard let uid = appSession.auth.userId else { return }
        errorMessage = nil
        for item in items {
            mediaOutbox.send(item, chatId: chatId, senderId: uid)
        }
    }

    private var otherMember: PublicProfile? {
        guard let chat, !chat.isGroup,
              let other = ChatIdentity.otherMemberId(in: chat, currentUid: appSession.auth.userId ?? "") else {
            return nil
        }
        return appSession.profile(for: other)
    }

    /// Small avatar next to incoming messages in group chats only.
    private func senderAvatar(for message: Message) -> MessageSenderAvatar? {
        guard chat?.isGroup == true, message.senderId != appSession.auth.userId else { return nil }
        let profile = appSession.profile(for: message.senderId)
        return MessageSenderAvatar(
            name: profile?.displayName ?? "Family",
            colorHex: profile?.avatarColor ?? AvatarPalette.colors[0],
            photoURL: profile?.photoURL
        )
    }

    private func senderName(for message: Message) -> String {
        appSession.profile(for: message.senderId)?.displayName ?? "Family"
    }

    private func statusText(for message: Message) -> String? {
        guard let chat else { return nil }
        return ReadReceiptLogic.statusText(
            for: message,
            messages: messages,
            chat: chat,
            currentUid: appSession.auth.userId ?? "",
            names: memberNames
        )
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
            mediaOutbox.reconcile(chatId: chatId, messageIds: messages.map(\.id))
        }
    }

    private func handleDraftChange(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            clearTyping()
            return
        }
        guard TypingPresence.shouldPublish(lastPublishedAt: lastTypingPublish) else { return }
        lastTypingPublish = Date()
        guard let uid = appSession.auth.userId else { return }
        Task { try? await repository.setTyping(chatId: chatId, uid: uid, isTyping: true) }
    }

    private func clearTyping() {
        lastTypingPublish = nil
        guard let uid = appSession.auth.userId else { return }
        Task { try? await repository.setTyping(chatId: chatId, uid: uid, isTyping: false) }
    }

    private func markRead() {
        guard let uid = appSession.auth.userId else { return }
        Task { try? await repository.markRead(chatId: chatId, uid: uid) }
    }

    private func applyReaction(_ tapped: Tapback, to message: Message) {
        guard let uid = appSession.auth.userId else { return }
        let next = TapbackLogic.toggled(message.tapbacks[uid], tapped: tapped)
        Task {
            try? await repository.setReaction(chatId: chatId, messageId: message.id, uid: uid, tapback: next)
        }
    }

    private func send() {
        guard let uid = appSession.auth.userId else { return }
        let text = draft
        draft = ""
        lastTypingPublish = nil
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

/// Mutable scroll bookkeeping for `ChatThreadView`. Not observable on purpose:
/// it changes every scroll frame and must not trigger view updates.
final class ChatAutoScrollTracker {
    var state = ChatAutoScroll()
    var contentFrame: CGRect = .zero
    var viewportHeight: CGFloat = 0
    var scrollScheduled = false
}

/// Opens the thread at the bottom without re-anchoring later size changes, so readers
/// of older messages are not shifted. iOS 17 relies on the first auto-scroll instead.
private struct InitialBottomScrollAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
        } else {
            content
        }
    }
}

/// Reports when the user is touching, dragging or flinging the message list.
/// Keyboard focus / typing is deliberately not involved.
private struct ChatScrollManipulationTracking: ViewModifier {
    let onChange: (Bool) -> Void

    @GestureState private var isTouching = false
    @State private var releaseTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                switch phase {
                case .tracking, .interacting, .decelerating:
                    onChange(true)
                case .idle, .animating:
                    // .animating is our own programmatic scroll, not the user.
                    onChange(false)
                @unknown default:
                    onChange(false)
                }
            }
        } else {
            // iOS 17: no scroll phase API. Treat any touch on the list as manipulation and
            // keep it for a short grace period after the finger lifts to cover the fling.
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isTouching) { _, state, _ in state = true }
                )
                .onChange(of: isTouching) { _, touching in
                    releaseTask?.cancel()
                    if touching {
                        onChange(true)
                    } else {
                        releaseTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(700))
                            guard !Task.isCancelled else { return }
                            onChange(false)
                        }
                    }
                }
        }
    }
}

struct MessageBubbleView: View {
    let message: Message
    let isOutgoing: Bool
    let senderName: String
    let showSenderName: Bool
    var senderAvatar: MessageSenderAvatar? = nil
    var statusText: String? = nil
    var currentUid: String = ""
    var names: [String: String] = [:]
    var onLongPress: () -> Void = {}
    var onInspect: (TapbackAggregate) -> Void = { _ in }
    var onOpenMedia: () -> Void = {}

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if isOutgoing { Spacer(minLength: 48) }
            if let senderAvatar, !isOutgoing {
                AvatarView(
                    name: senderAvatar.name,
                    colorHex: senderAvatar.colorHex,
                    photoURL: senderAvatar.photoURL,
                    size: 28
                )
                // Line the avatar up with the bubble rather than the timestamp row.
                .padding(.bottom, 16)
            }
            VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 2) {
                if showSenderName {
                    Text(senderName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                if message.isMedia {
                    MediaBubbleContent(message: message, onOpen: onOpenMedia, onLongPress: onLongPress)
                } else {
                    Text(MessageHelpers.previewText(for: message))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .foregroundStyle(isOutgoing ? .white : .primary)
                        .background(isOutgoing ? Color.accentColor : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .onLongPressGesture(perform: onLongPress)
                }
                let aggregates = TapbackLogic.aggregates(from: message.tapbacks, currentUid: currentUid)
                if !aggregates.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(aggregates) { item in
                            Button {
                                onInspect(item)
                            } label: {
                                Text("\(item.tapback.emoji) \(item.count)")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(item.includesCurrentUser ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemBackground), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing: 6) {
                    Text(RelativeTimestamp.messageTime(from: message.createdAt))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if let statusText {
                        Text(statusText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !isOutgoing { Spacer(minLength: 48) }
        }
    }
}

struct MessageSenderAvatar: Equatable {
    var name: String
    var colorHex: String
    var photoURL: String?
}

struct TapbackPickerOverlay: View {
    let current: Tapback?
    let onPick: (Tapback) -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
            HStack(spacing: 18) {
                ForEach(Tapback.allCases, id: \.self) { tapback in
                    Button {
                        onPick(tapback)
                    } label: {
                        Text(tapback.emoji)
                            .font(.system(size: 30))
                            .padding(8)
                            .background(current == tapback ? Color.accentColor.opacity(0.2) : Color.clear, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .shadow(radius: 12)
        }
    }
}
