import SwiftUI

struct ChatListView: View {
    @Environment(AppSession.self) private var appSession
    @State private var showNewChat = false
    @State private var showSettings = false
    @State private var showEvents = false
    @State private var showBookmarks = false
    /// Bookmark picked in the list; opened once the list has closed.
    @State private var pickedBookmark: MessageBookmark?
    @State private var updateError: String?
    /// Chat to delete from the list, once confirmed.
    @State private var chatToDelete: Chat?
    /// Open chat on iPhone.
    @State private var path: [String] = []
    @State private var closedChatNotice: String?
    @State private var searchText = ""
    @State private var messageSearch = MessageSearch()
    @State private var onThisDay = OnThisDayPhotos()
    /// "On This Day" photo that is open full screen.
    @State private var openMemory: MediaViewerTarget?
    /// Open chat on iPad.
    @State private var selectedChatId: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    /// By device, not window width: resizing an iPad window must not swap the layout's root,
    /// which would drop the open chat's draft, and a large iPhone in landscape keeps the
    /// one-column layout. The split view collapses to one column by itself.
    private let usesSplitView = UIDevice.current.userInterfaceIdiom == .pad

    var body: some View {
        Group {
            if usesSplitView {
                splitLayout
            } else {
                stackLayout
            }
        }
        .sheet(isPresented: $showNewChat) {
            NewChatView { chat in
                showNewChat = false
                open(chat.id)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showEvents) {
            EventsSheet()
        }
        .sheet(isPresented: $showBookmarks, onDismiss: openPickedBookmark) {
            BookmarksView { bookmark in
                pickedBookmark = bookmark
                showBookmarks = false
            }
        }
        .alert("Chat not updated", isPresented: Binding(
            get: { updateError != nil },
            set: { if !$0 { updateError = nil } }
        )) {
            Button("OK", role: .cancel) { updateError = nil }
        } message: {
            Text(updateError ?? "")
        }
        .alert("Delete this chat?", isPresented: Binding(
            get: { chatToDelete != nil },
            set: { if !$0 { chatToDelete = nil } }
        ), presenting: chatToDelete) { chat in
            Button("Delete", role: .destructive) { delete(chat) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It's only removed from your list. A new message brings it back with all its messages.")
        }
        .sheet(item: Binding(
            get: { appSession.openedJoinLink },
            set: { appSession.openedJoinLink = $0 }
        )) { link in
            JoinGroupView(code: link.code)
        }
        .alert("Profile", isPresented: Binding(
            get: { appSession.profileError != nil && !showSettings },
            set: { if !$0 { appSession.profileError = nil } }
        )) {
            Button("OK", role: .cancel) { appSession.profileError = nil }
        } message: {
            Text(appSession.profileError ?? "")
        }
        .alert("Chat closed", isPresented: Binding(
            get: { closedChatNotice != nil },
            set: { if !$0 { closedChatNotice = nil } }
        )) {
            Button("OK", role: .cancel) { closedChatNotice = nil }
        } message: {
            Text(closedChatNotice ?? "")
        }
        .quickSaveAlert()
        .onChange(of: appSession.closedChat) { _, closed in
            if let closed { close(closed) }
        }
        .onChange(of: appSession.pendingChatId) { _, chatId in
            openPendingChat(chatId)
        }
        .onAppear {
            openPendingChat(appSession.pendingChatId)
            updateOnThisDay()
        }
        .onChange(of: appSession.chatList.map(\.id)) { updateOnThisDay() }
        // Midnight or another time zone, also when that happened while the app was suspended.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            updateOnThisDay()
        }
        .onChange(of: memories) { _, memories in
            // The photo that is open full screen was deleted.
            if let openMemory, !memories.contains(where: { MediaViewerTarget(message: $0) == openMemory }) {
                self.openMemory = nil
            }
        }
        .fullScreenCover(item: $openMemory) { MediaViewer(target: $0) }
        // This whole screen: an open chat doesn't count, only signing out.
        .onDisappear {
            messageSearch.reset()
            onThisDay.stop()
        }
    }

    /// Photos from this day in earlier years.
    private var memories: [Message] {
        onThisDay.photos(blockedUids: appSession.blockedUids)
    }

    private func updateOnThisDay() {
        onThisDay.update(uid: appSession.auth.userId, chats: appSession.chatList)
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func updateSearch() {
        // An unloaded list isn't "no chats": search would delete what it saved for them.
        guard let uid = appSession.auth.userId, appSession.chatListLoaded || !isSearching else { return }
        messageSearch.search(searchText, uid: uid, chatIds: Set(appSession.chatList.map(\.id)))
    }

    /// Opens the chat at the message. The search stays, to come back to.
    private func openResult(_ result: MessageSearchResult) {
        openMessage(result.message.id, chatId: result.chatId)
    }

    private func openPickedBookmark() {
        guard let bookmark = pickedBookmark else { return }
        pickedBookmark = nil
        openMessage(bookmark.id, chatId: bookmark.chatId)
    }

    private func openMessage(_ messageId: String, chatId: String) {
        appSession.messageToOpen = MessageLocation(chatId: chatId, messageId: messageId)
        open(chatId)
    }

    /// Mark as Unread, or Mark as Read for an unread chat.
    private func unreadButton(for chat: Chat) -> some View {
        let isUnread = ReadReceiptLogic.isUnread(chat: chat, currentUid: appSession.auth.userId ?? "")
        return Button(
            isUnread ? "Mark as Read" : "Mark as Unread",
            systemImage: isUnread ? "message" : "message.badge"
        ) {
            setUnread(!isUnread, chatId: chat.id)
        }
    }

    private func setUnread(_ unread: Bool, chatId: String) {
        Task {
            do {
                try await appSession.setUnread(unread, chatId: chatId)
            } catch {
                updateError = "Couldn't mark the chat as \(unread ? "unread" : "read"). Please try again."
            }
        }
    }

    private func pinButton(for chat: Chat) -> some View {
        Button("Pin", systemImage: "pin") { setPinned(true, chatId: chat.id) }
    }

    private func setPinned(_ pinned: Bool, chatId: String) {
        withAnimation {
            appSession.setPinned(pinned, chatId: chatId) {
                updateError = "Couldn't \(pinned ? "pin" : "unpin") the chat. Please try again."
            }
        }
    }

    private func reorderPins(_ chatIds: [String]) {
        appSession.reorderPins(chatIds) {
            updateError = "Couldn't move the pinned chat. Please try again."
        }
    }

    /// The menu of a chat in the grid: like a row's, with Unpin.
    private func pinnedMenu(for chatId: String) -> [UIMenuElement] {
        guard let chat = appSession.pinnedChats.first(where: { $0.id == chatId }) else { return [] }
        var items = [UIAction(title: "Unpin", image: UIImage(systemName: "pin.slash")) { _ in
            setPinned(false, chatId: chatId)
        }]
        if chat.lastMessageAt != nil {
            let isUnread = ReadReceiptLogic.isUnread(chat: chat, currentUid: appSession.auth.userId ?? "")
            items.append(UIAction(
                title: isUnread ? "Mark as Read" : "Mark as Unread",
                image: UIImage(systemName: isUnread ? "message" : "message.badge")
            ) { _ in setUnread(!isUnread, chatId: chatId) })
        }
        items.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            chatToDelete = chat
        })
        return items
    }

    private func deleteButton(for chat: Chat, role: ButtonRole? = nil) -> some View {
        Button("Delete", systemImage: "trash", role: role) { chatToDelete = chat }
    }

    private func delete(_ chat: Chat) {
        // On iPad it may be open beside the list.
        if selectedChatId == chat.id { selectedChatId = nil }
        withAnimation {
            appSession.hideChat(chat) {
                updateError = "Couldn't delete the chat. Please try again."
            }
        }
    }

    /// Rows of a plain list are black in dark mode, whatever is behind the list. nil keeps the
    /// system's: in light mode, and on iPad, where the list keeps its look.
    private var rowBackground: Color? {
        colorScheme == .dark && !usesSplitView ? .appBackground : nil
    }

    private var stackLayout: some View {
        NavigationStack(path: $path) {
            listColumn {
                List { rows.listRowBackground(rowBackground) }
            }
            .appScreenBackground()
            // The ring around overlapping group photos.
            .backgroundStyle(Color.appBackground)
            .navigationDestination(for: String.self) { chatId in
                ChatThreadView(chatId: chatId) {
                    path.removeAll { $0 == chatId }
                }
                .background { OtherUnreadOnBackButton(chatId: chatId) }
            }
        }
    }

    private var splitLayout: some View {
        NavigationSplitView(
            columnVisibility: $columnVisibility,
            preferredCompactColumn: compactColumn
        ) {
            listColumn {
                List(selection: $selectedChatId) { rows }
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 420)
        } detail: {
            if let selectedChatId {
                ChatThreadView(chatId: selectedChatId) {
                    self.selectedChatId = nil
                }
                .background { OtherUnreadOnBackButton(chatId: selectedChatId) }
                // Each chat gets its own draft, listeners, and scroll position.
                .id(selectedChatId)
            } else {
                ContentUnavailableView(
                    "No chat selected",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("Choose a chat from the list.")
                )
                .appScreenBackground()
            }
        }
        // Side by side in portrait too, instead of the list sliding over the chat.
        .navigationSplitViewStyle(.balanced)
        .onChange(of: appSession.chatList.map(\.id)) { old, new in
            selectedChatId = ChatSplitNavigation.selection(selectedChatId, afterListChangedFrom: old, to: new)
        }
    }

    /// The column a narrow iPad window shows: the open chat, or the list when none is open.
    private var compactColumn: Binding<NavigationSplitViewColumn> {
        Binding(
            get: { selectedChatId == nil ? .sidebar : .detail },
            set: { column in
                guard column == .sidebar else { return }
                selectedChatId = ChatSplitNavigation.selection(
                    afterShowingList: selectedChatId,
                    isNarrow: horizontalSizeClass == .compact
                )
            }
        )
    }

    /// Unanswered group invites, the pinned chats, photos from this day in earlier years, then the
    /// other chats.
    @ViewBuilder
    private var rows: some View {
        ForEach(appSession.groupInvites) { invite in
            GroupInviteRow(invite: invite) { open(invite.chatId) }
                .selectionDisabled()
        }
        let pinnedIds = appSession.pinnedChats.map(\.id)
        if !pinnedIds.isEmpty {
            PinnedChatsGrid(
                chatIds: pinnedIds,
                columns: appSession.pins.columns,
                openChatId: usesSplitView ? selectedChatId : nil,
                onOpen: open,
                onReorder: reorderPins,
                menu: pinnedMenu
            )
            .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
            .listRowSeparator(.hidden)
            .selectionDisabled()
        }
        if !memories.isEmpty {
            OnThisDayRow(photos: memories) { photo in
                VoicePlayer.shared.pause()
                openMemory = MediaViewerTarget(message: photo)
            }
            .selectionDisabled()
        }
        ForEach(appSession.unpinnedChats) { chat in
            NavigationLink(value: chat.id) {
                ChatRowView(chat: chat)
            }
            .swipeActions(edge: .leading) {
                // A chat without messages has nothing to come back to.
                if chat.lastMessageAt != nil {
                    unreadButton(for: chat).tint(.blue)
                }
                pinButton(for: chat).tint(.orange)
            }
            .swipeActions(edge: .trailing) {
                // Red, but without the destructive role: that takes the row away before the
                // question is answered.
                deleteButton(for: chat).tint(.red)
            }
            .contextMenu {
                pinButton(for: chat)
                if chat.lastMessageAt != nil { unreadButton(for: chat) }
                deleteButton(for: chat, role: .destructive)
            }
        }
    }

    /// The chat list screen around `list`: empty state, error banner, title, and buttons.
    private func listColumn(@ViewBuilder list: () -> some View) -> some View {
        Group {
            if isSearching {
                MessageSearchResultsView(search: messageSearch, text: searchText, rowBackground: rowBackground, onOpen: openResult)
            } else if appSession.listedChats.isEmpty && appSession.groupInvites.isEmpty {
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
                list()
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
        .searchable(text: $searchText, prompt: "Search messages")
        .onChange(of: searchText) { updateSearch() }
        .onChange(of: appSession.chatList.map(\.id)) { updateSearch() }
        .onChange(of: appSession.chatListLoaded) { updateSearch() }
        .navigationTitle("Chats")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showEvents = true
                } label: {
                    Image(systemName: "gift")
                }
                .accessibilityLabel("Birthdays & Events")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showBookmarks = true
                } label: {
                    Image(systemName: "bookmark")
                }
                .accessibilityLabel("Bookmarks")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showNewChat = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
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
        updateOnThisDay()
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
        .foregroundStyle(Color.smallPrint)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    /// Leaves a chat the user can no longer read.
    private func close(_ closed: AppSession.ClosedChat) {
        path.removeAll { $0 == closed.chatId }
        if selectedChatId == closed.chatId { selectedChatId = nil }
        Task {
            // Lets the chat and any sheet on top of it finish closing: an alert can't be
            // shown while they do. Until then, repeated reports of this chat are ignored.
            try? await Task.sleep(for: .milliseconds(700))
            if appSession.closedChat == closed { appSession.closedChat = nil }
            if let notice = closed.notice { closedChatNotice = notice }
        }
    }

    private func openPendingChat(_ chatId: String?) {
        guard let chatId, !chatId.isEmpty else { return }
        // They would cover the chat.
        showNewChat = false
        showSettings = false
        showEvents = false
        // The chat asked for now wins over a bookmark picked just before.
        pickedBookmark = nil
        showBookmarks = false
        openMemory = nil
        open(chatId)
        _ = appSession.consumePendingChatId()
    }

    private func open(_ chatId: String) {
        if usesSplitView {
            selectedChatId = chatId
        } else if path.last != chatId {
            path.append(chatId)
        }
        appSession.unhideOpenedChat(chatId)
    }
}

/// "Kraig invited you to “Family”", with Join and Decline.
struct GroupInviteRow: View {
    @Environment(AppSession.self) private var appSession
    let invite: GroupInvite
    var onJoined: () -> Void

    @State private var isAnswering = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(invite.message, systemImage: "person.2.badge.plus")
                .font(.headline)
            HStack(spacing: 12) {
                Button("Join") { answer(accept: true) }
                    .buttonStyle(.accentProminent)
                Button("Decline") { answer(accept: false) }
                    .buttonStyle(.bordered)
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

    private func answer(accept: Bool) {
        guard !isAnswering else { return }
        isAnswering = true
        errorText = nil
        Task {
            do {
                try await appSession.answer(invite, accept: accept)
                if accept { onJoined() }
            } catch {
                errorText = error.localizedDescription
            }
            isAnswering = false
        }
    }
}

struct ChatRowView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let chat: Chat

    private static let avatarSize: CGFloat = 54
    private static let spacing: CGFloat = 14

    var body: some View {
        HStack(spacing: Self.spacing) {
            ChatAvatarView(chat: chat, size: Self.avatarSize)
            VStack(alignment: .leading, spacing: 4) {
                if dynamicTypeSize.isAccessibilitySize {
                    // Large text: the name gets the full width, with the time below it.
                    title
                        .lineLimit(4)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        mutedIcon
                        time
                            .lineLimit(2)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        title
                            .lineLimit(2)
                        mutedIcon
                        Spacer(minLength: 4)
                        time
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                HStack(spacing: 8) {
                    preview
                        .font(.subheadline.weight(isUnread ? .medium : .regular))
                        .foregroundStyle(isUnread ? Color.primary : .smallPrint)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isUnread {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 12, height: 12)
                            .accessibilityElement()
                            .accessibilityLabel("Unread")
                    }
                }
            }
        }
        .padding(.vertical, 6)
        // Start the separator at the text, not at the initials inside an avatar.
        .alignmentGuide(.listRowSeparatorLeading) { _ in Self.avatarSize + Self.spacing }
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(appSession.title(for: chat))
            .font(.headline.weight(isUnread ? .bold : .medium))
    }

    @ViewBuilder
    private var mutedIcon: some View {
        if chat.isMuted(by: currentUid) {
            Image(systemName: "bell.slash.fill")
                .font(.caption)
                .foregroundStyle(Color.smallPrint)
                .accessibilityLabel("Muted")
        }
    }

    private var time: some View {
        Text(RelativeTimestamp.string(from: chat.lastMessageAt ?? chat.updatedAt))
            .font(.caption.weight(isUnread ? .semibold : .regular))
            .foregroundStyle(isUnread ? Color.accentColor : .smallPrint)
    }

    /// The last message; in a group it starts with the sender's name in their color.
    private var preview: Text {
        guard let text = chat.lastMessageText, !text.isEmpty else { return Text("No messages yet") }
        guard let sender = ChatListRowLogic.senderLabel(
            for: chat, currentUid: currentUid, profiles: appSession.publicProfiles
        ) else { return Text(verbatim: text) }
        let hex = chat.lastMessageSenderId.flatMap { appSession.profile(for: $0)?.avatarColor }
        let name = Text(verbatim: "\(sender):")
            .fontWeight(.semibold)
            .foregroundStyle(hex.map(AvatarPalette.textColor(from:)) ?? .smallPrint)
        return Text("\(name) \(Text(verbatim: text))")
    }

    private var currentUid: String {
        appSession.auth.userId ?? ""
    }

    private var isUnread: Bool {
        ReadReceiptLogic.isUnread(chat: chat, currentUid: currentUid)
    }
}

/// The other person's photo or initials, or a group's members.
struct ChatAvatarView: View {
    @Environment(AppSession.self) private var appSession
    let chat: Chat
    let size: CGFloat

    var body: some View {
        if chat.isGroup {
            GroupAvatarView(
                cluster: ChatListRowLogic.cluster(for: chat, currentUid: currentUid),
                profiles: appSession.publicProfiles.named(in: chat),
                size: size
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ChatListRowLogic.clusterDescription(
                for: chat, currentUid: currentUid, profiles: appSession.publicProfiles
            ))
        } else {
            AvatarView(
                name: appSession.title(for: chat),
                colorHex: otherMember?.avatarColor ?? AvatarPalette.colors[0],
                photoURL: otherMember?.photoURL,
                size: size
            )
            // The title right next to it is the same name.
            .accessibilityHidden(true)
        }
    }

    private var currentUid: String {
        appSession.auth.userId ?? ""
    }

    /// The other person's public card in a 1:1 chat.
    private var otherMember: PublicProfile? {
        guard !chat.isGroup,
              let other = ChatIdentity.otherMemberId(in: chat, currentUid: currentUid) else {
            return nil
        }
        return appSession.profile(for: other)
    }
}
