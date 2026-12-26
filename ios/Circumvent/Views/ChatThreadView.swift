import SwiftUI
import Combine
import PhotosUI
import FirebaseFirestore

struct ChatThreadView: View {
    @Environment(AppSession.self) private var appSession
    @Environment(MediaOutbox.self) private var mediaOutbox
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    let chatId: String
    /// The user left this group from Info; take the thread off the screen.
    var onLeft: () -> Void = {}

    @State private var chat: Chat?
    /// The server says the user is no longer in this chat (or it is gone).
    @State private var accessLost = false
    /// Leaving from Info is under way, or done once `hasLeft` is set.
    @State private var isLeaving = false
    @State private var hasLeft = false
    /// The loaded part of the chat: the newest messages and as many older ones as were scrolled to.
    @State private var messages: [Message] = []
    @State private var hasOlderMessages = false
    @State private var draft = ""
    /// Formatting of the draft after the advanced composer was closed without sending. The
    /// message box shows and edits only the words.
    @State private var formattedDraft: RichText?
    /// Effect picked for the draft in the advanced composer.
    @State private var draftEffect: MessageEffect?
    /// Draft open in the effect picker, from holding Send.
    @State private var effectPickerDraft: AdvancedDraft?
    @State private var effects = MessageEffectPlayer()
    /// The draft kept from an earlier visit was put back.
    @State private var hasRestoredDraft = false
    /// That draft's text, until the message box has it.
    @State private var restoredText: String?
    /// Draft open in the advanced composer.
    @State private var advancedDraft: AdvancedDraft?
    /// Empties the message box on send, also when dictation is still running.
    @State private var composer = ComposerController()
    @State private var errorMessage: String?
    /// Notification replies that weren't sent and are now in the message box.
    @State private var restoredReplyIds: Set<String> = []
    @State private var showInfo = false
    @State private var chatListener: ListenerRegistration?
    @State private var messagePager: MessagePager?
    @State private var typingListener: ListenerRegistration?
    /// When the others last typed, from the chat's typing documents.
    @State private var typingAt: [String: Date] = [:]
    @State private var typingPulse = TypingPulse()
    @State private var readMarker = ReadMarker()
    /// The time that typing lines and date lines are shown for. Only moved on when that changes
    /// what they show: each change updates the whole thread.
    @State private var typingNow = Date()
    @State private var reactionTarget: Message?
    /// Message the emoji keyboard is up for, to react with any emoji.
    @State private var emojiReactionTarget: Message?
    /// Message open in the "Select Text" sheet.
    @State private var selectTextTarget: Message?
    /// Own message open in the "Edit Message" sheet.
    @State private var editDraft: MessageEditDraft?
    /// Own message waiting for the "Delete for everyone?" confirmation.
    @State private var deleteTarget: Message?
    /// ID of the message being replied to; goes with the next thing sent.
    @State private var replyTargetId: String?
    /// Message a tapped quote or a search result just jumped to.
    @State private var highlightedMessageId: String?
    @State private var jumpTask: Task<Void, Never>?
    /// Everyone's pinned messages in this chat, newest pin first.
    @State private var pins: [MessagePin] = []
    @State private var pinsListener: ListenerRegistration?
    /// People who asked to join with the group's link.
    @State private var joinRequests: [String] = []
    @State private var joinRequestsListener: ListenerRegistration?
    @State private var showPins = false
    /// Pinned message picked in the list; jumped to once the list has closed.
    @State private var pickedPinId: String?
    /// Pinned message to scroll to now.
    @State private var pinIdToOpen: String?
    /// Originals that replies quote, and pinned messages, that aren't in the loaded part of the chat.
    @State private var quotedOriginals = QuotedOriginals()
    @State private var inspector: TapbackAggregate?
    @State private var showPollComposer = false
    /// What the poll composer opens with: empty, or a poll that couldn't be sent.
    @State private var pollDraft = PollDraft()
    /// Poll whose voters are listed.
    @State private var pollVotesTargetId: String?
    /// Game whose screen is open.
    @State private var openGame: OpenGame?
    /// A game was asked for and isn't there yet.
    @State private var isStartingGame = false
    /// The games whose cards are on screen, and the open one.
    @State private var gameFollower = GameFollower()
    /// Temporary; see `ChatSurprise`.
    @State private var surpriseWatch = ChatSurpriseWatch()
    /// Something the + button opened is up.
    @State private var isAttaching = false
    /// Shared list opened from the thread line about it.
    @State private var openList: SharedListLink?
    @State private var reportTarget: ReportTarget?
    @State private var showCamera = false
    @State private var viewerTarget: MediaViewerTarget?
    /// Per-frame scroll bookkeeping. A plain class so scrolling does not re-render the view.
    @State private var autoScroll = ChatAutoScrollTracker()
    /// Changes to build the list anew; see `checkNewestRowIsShown`.
    @State private var listGeneration = 0
    /// Pulling the thread to the left shows when each message was sent.
    @State private var timeReveal = ThreadTimeReveal()
    /// Where the user left off, when they came back to messages they hadn't read.
    @State private var unreadJump = UnreadJump()
    /// That spot is above the visible part of the thread.
    @State private var showsJumpToLastRead = false
    /// Older messages are loading to get to that spot.
    @State private var isFindingLastRead = false
    /// The thread was opened with its chat known, so what was unread is noted. Until then
    /// nothing is marked read.
    @State private var hasNotedUnread = false
    /// Style this device saved before styles were shared; shown until a shared one is set.
    @State private var localThreadStyle: ThreadStyle?
    @State private var showPaywall = false
    /// The chat's background image, once loaded.
    @State private var backgroundImage: UIImage?
    /// The area chosen for `backgroundImage`. Changes with it, so a replaced photo that is
    /// still up keeps its own.
    @State private var backgroundArea: BackgroundArea?
    /// Voice recording for this thread's composer.
    @State private var recorder = VoiceRecorder()
    /// Hold-to-record: the finger is down on the mic and a recording is running.
    @State private var holdActive = false
    @State private var holdOffset: CGFloat = 0
    @State private var showMicDenied = false
    /// Quick video message, recorded with the video button.
    @State private var videoRecorder = VideoMessageRecorder()
    /// The finger is down on the video button and a recording is running.
    @State private var videoHoldActive = false
    @State private var videoHoldOffset: CGFloat = 0
    @State private var voiceHint: String?
    /// When this thread opened; only voice messages sent after this can auto-play.
    @State private var openedAt = Date()
    /// Hold to record, and auto-play new voice messages while this chat is open.
    @LiveModeStorage private var liveMode
    @LabsStorage private var recordLayout: ComposerRecordLayout

    private static let failedReplyText =
        "Your reply from the notification wasn't sent. It's in the message box so you can try again."
    private static let bottomAnchorId = "chat-thread-bottom"
    private static let bottomAnchorHeight: CGFloat = 1
    /// 8 below the newest message, with `ThreadLift.edge`.
    private static let listBottomPadding: CGFloat = 8 - ThreadLift.edge
    private static let jumpButtonBottomSpacing: CGFloat = 4
    private static let scrollSpace = "chat-thread-scroll"
    /// Hold-to-record: drag the mic or video button this far left to cancel.
    private static let slideToCancelDistance: CGFloat = 110

    private let repository = ChatRepository()
    private let gameRepository = GameRepository()
    private let typingTicker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Live from the chat listener. The chat list's copy covers the moment before that
    /// listener's first snapshot.
    private var currentChat: Chat? {
        chat ?? appSession.chatList.first { $0.id == chatId }
    }

    /// Access was lost some other way than leaving from here, which closes the thread.
    private var showsAccessLost: Bool {
        accessLost && !isLeaving
    }

    /// The other person in this 1:1 chat, when the current user has blocked them.
    private var blockedUid: String? {
        ModerationLogic.blockedPerson(
            in: currentChat, currentUid: appSession.auth.userId, blockedUids: appSession.blockedUids
        )
    }

    private var threadStyle: ThreadStyle {
        ThreadStyle.resolved(shared: currentChat?.threadStyle, local: localThreadStyle)
    }

    /// The chat's shared background. Messages use their see-through look as soon as this is
    /// set, so rows don't change size when the image itself arrives.
    private var backgroundPath: String? {
        currentChat?.backgroundPath
    }

    var body: some View {
        VStack(spacing: 0) {
            joinRequestsBar
            pinnedBar
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        // The only lazy stack, with everything in it: see `ThreadSegments`.
                        LazyVStack(alignment: .leading, spacing: threadStyle.rowSpacing) {
                            let runStarts = threadStyle == .leftAligned
                                ? ThreadGrouping.runStartIds(messages)
                                : []
                            if hasOlderMessages {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .accessibilityLabel("Loading older messages")
                            }
                            let surprise = ChatSurprise.places(of: surpriseWatch.lines, in: messages)
                            let dayStarts = ThreadDays.startIds(
                                ChatSurprise.dayRows(messages, places: surprise) + pendingMedia.map { ($0.id, $0.createdAt) }
                            )
                            // A date line already separates people, so rows below one get no extra space.
                            let senderChanges = ThreadGrouping.senderChangeIds(messages).subtracting(dayStarts)
                            let segments = autoScroll.segments.update(messages)
                            ForEach(segments) { segment in
                                VStack(alignment: .leading, spacing: threadStyle.rowSpacing) {
                                    ForEach(segment.messages) { message in
                                        withDividers(
                                            day: dayStarts.contains(message.id) ? message.createdAt : nil,
                                            isFirstUnread: message.id == unreadJump.dividerId,
                                            surprise: surprise[message.id] ?? [],
                                            dayStarts: dayStarts
                                        ) {
                                            messageRow(
                                                for: message,
                                                startsRun: runStarts.contains(message.id),
                                                onOpenOriginal: { jumpToOriginal(of: message, proxy: proxy) }
                                            )
                                            .sentTime(
                                                message.isSystem ? nil : RelativeTimestamp.messageTime(for: message.createdAt),
                                                // A deleted message already says when it was deleted.
                                                spoken: message.isSystem || message.isDeleted
                                                    ? nil
                                                    : RelativeTimestamp.messageStamp(for: message.createdAt, now: typingNow)
                                            )
                                            .modifier(ReplyJumpHighlight(isOn: highlightedMessageId == message.id))
                                        }
                                        .padding(.top, senderChanges.contains(message.id) ? threadStyle.senderChangeSpacing : 0)
                                        .id(message.id)
                                        .modifier(ChatRowFoldTracking { fold in
                                            rowGeometryChanged(id: message.id, fold: fold, proxy: proxy)
                                        } onDisappear: {
                                            guard autoScroll.forgetRow(message.id) else { return }
                                            // Not `gameId`, which a card deleted meanwhile no longer has.
                                            // A card has the same id as its game.
                                            gameFollower.cardDisappeared(message.id)
                                        })
                                        .onGeometryChange(for: CGRect.self) { geometry in
                                            geometry.frame(in: .named(Self.scrollSpace))
                                        } action: { frame in
                                            autoScroll.rowMoved(message.id, to: frame)
                                        }
                                        .onAppear {
                                            autoScroll.rowAppeared(message.id)
                                            gameCardAppeared(message)
                                        }
                                    }
                                }
                                .padding(.bottom, segment.id == segments.last?.id ? ThreadLift.edge : 0)
                            }
                            ForEach(pendingMedia, id: \.rowId) { item in
                                withDividers(day: dayStarts.contains(item.id) ? item.createdAt : nil) {
                                    PendingMediaBubble(
                                        item: item,
                                        onRetry: { mediaOutbox.retry(item.id) },
                                        onDiscard: { mediaOutbox.discard(item.id) },
                                        leadingInset: pendingMediaLeadingInset
                                    )
                                    .sentTime(nil, spoken: nil)
                                }
                                .padding(.top, dayStarts.contains(item.id) ? 0 : pendingMediaTopSpacing(for: item))
                                .id(item.rowId)
                                .modifier(ChatRowFoldTracking { fold in
                                    rowGeometryChanged(id: item.rowId, fold: fold, proxy: proxy)
                                } onDisappear: {
                                    autoScroll.forgetRow(item.rowId)
                                })
                            }
                        }
                        .id(listGeneration)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, Self.listBottomPadding)
                        if showsJumpToLastRead {
                            // Room for the button, so it doesn't cover the newest message.
                            JumpToLastReadButton(isLoading: false) {}
                                .padding(.bottom, Self.jumpButtonBottomSpacing)
                                .hidden()
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { autoScroll.jumpButtonRoom = $0 }
                        }
                        // Always-present target so "scroll to bottom" includes the padding.
                        Color.clear
                            .frame(height: Self.bottomAnchorHeight)
                            .id(Self.bottomAnchorId)
                            // Here only because the compiler gives up on a longer chain below.
                            .onChange(of: PlusStore.shared.isTestBuild) { startSurprise() }
                    }
                    .revealsSentTimes(timeReveal, isEnabled: reactionTarget == nil)
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named(Self.scrollSpace))
                    } action: { frame in
                        autoScroll.contentFrame = frame
                        updateScrollGeometry(proxy)
                    }
                    // Outside of what is measured above: the rest of the thread doesn't know of it.
                    .modifier(ThreadLiftSpace(lift: autoScroll.lift))
                }
                .coordinateSpace(name: Self.scrollSpace)
                .environment(\.messageMenuTargetId, reactionTarget?.id)
                .messageMenuViewport()
                .modifier(MessageEffectShake(player: effects))
                .onChange(of: reactionTarget != nil) { _, isOpen in
                    if isOpen { emojiReactionTarget = nil }
                    perform(autoScroll.state.setMenuOpen(isOpen, now: Date()), proxy: proxy)
                }
                // Like Messages: the keyboard follows the finger down and closes.
                .scrollDismissesKeyboard(.interactively)
                .modifier(InitialBottomScrollAnchor())
                .onGeometryChange(for: ThreadViewport.self) { geometry in
                    ThreadViewport(height: geometry.size.height, topInset: geometry.safeAreaInsets.top)
                } action: { viewport in
                    autoScroll.viewportHeight = viewport.height
                    autoScroll.topInset = viewport.topInset
                    updateScrollGeometry(proxy)
                }
                .modifier(ChatScrollManipulationTracking { manipulating in
                    perform(autoScroll.state.setUserManipulating(manipulating, now: Date()), proxy: proxy)
                    guard !manipulating else { return }
                    if autoScroll.lift.dragEnded() { scrollToBottom(proxy) }
                    messagePager?.insertHeldPage()
                } onDragBegan: {
                    autoScroll.lift.dragBegan()
                })
                .onAppear {
                    // Re-arm a delayed scroll that was cancelled when the thread went off screen.
                    perform(autoScroll.state.delayElapsed(now: Date()), proxy: proxy)
                    // Cancelled then too.
                    checkLastReadPosition()
                    checkNewestRowIsShown(proxy)
                }
                .onDisappear {
                    autoScroll.cancelDelayedScroll()
                    autoScroll.cancelFinishScroll()
                    autoScroll.forgetRestingPlace()
                    autoScroll.cancelSettledCheck()
                    autoScroll.cancelRestingCheck()
                    jumpTask?.cancel()
                    _ = autoScroll.state.endJump(now: Date())
                    highlightedMessageId = nil
                }
                .onChange(of: appSession.messageToOpen, initial: true) { _, location in
                    guard let location, location.chatId == chatId else { return }
                    appSession.messageToOpen = nil
                    jump(to: location.messageId, waitsForChat: true, proxy: proxy)
                }
                .onChange(of: pinIdToOpen) { _, id in
                    guard let id else { return }
                    pinIdToOpen = nil
                    jump(to: id, proxy: proxy)
                }
                .onChange(of: messages) { oldValue, newValue in
                    if ChatAutoScroll.hasOlderRowsAdded(old: oldValue, new: newValue) { keepPlace(proxy) }
                    if oldValue.isEmpty, !newValue.isEmpty { openAtBottom(proxy) }
                    rowsChanged(ChatAutoScroll.changedIds(old: oldValue, new: newValue), proxy: proxy)
                    voiceMessagesChanged(old: oldValue, new: newValue)
                }
                .onChange(of: gameFollower.games) { oldValue, newValue in
                    // A card has the same id as its game.
                    rowsChanged(newValue.keys.filter { oldValue[$0] != newValue[$0] }, proxy: proxy)
                }
                .onChange(of: mediaOutbox.deliveredIds) { _, _ in
                    let confirmed = mediaOutbox.confirmingDelivered(messages)
                    if confirmed != messages { messages = confirmed }
                }
                // Not when older messages load.
                .onChange(of: messages.last?.id) { _, _ in
                    markRead()
                }
                .onChange(of: pendingMedia) { oldValue, newValue in
                    rowsChanged(newValue.filter { !oldValue.contains($0) }.map(\.rowId), proxy: proxy)
                }
                .onChange(of: chat) { oldValue, newValue in
                    // So typing that is already over isn't shown until the next tick.
                    if oldValue?.typingAt != newValue?.typingAt { updateTypingNow(Date()) }
                    // Read receipts / delivery status live on the chat document.
                    // Typing in older app versions also changes it but shows nothing new in the list.
                    rowsChanged(statusChangedIds(oldChat: oldValue, newChat: newValue), proxy: proxy)
                    markReadIfNews(oldChat: oldValue, newChat: newValue)
                }
                // The list ends where the composer and the bars above it begin.
                .overlay(alignment: .bottom) {
                    MessageEffectOverlay(player: effects)
                    ZStack {
                        if showsJumpToLastRead {
                            JumpToLastReadButton(isLoading: isFindingLastRead) { jumpToLastRead(proxy: proxy) }
                                .padding(.bottom, Self.jumpButtonBottomSpacing)
                                .padding(.horizontal, 12)
                                .transition(.opacity)
                        }
                    }
                    // Only the button: the room for it in the list must not grow bit by bit.
                    .animation(.easeOut(duration: 0.2), value: showsJumpToLastRead)
                }
            }

            Group {
                if showsAccessLost {
                    accessLostNotice
                } else if let blockedUid {
                    blockedBar(for: blockedUid)
                } else {
                    bottomBar
                }
            }
            .layoutPriority(1)
        }
        .modifier(ChatBackgroundLayer(isSet: backgroundPath != nil, image: backgroundImage, area: backgroundArea))
        .task(id: backgroundPath) { await loadBackground() }
        .navigationTitle(currentChat.map { appSession.title(for: $0) } ?? "Chat")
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
                if !showsAccessLost {
                    Button("Info") { showInfo = true }
                        .disabled(currentChat == nil)
                }
            }
        }
        .sheet(isPresented: $showInfo, onDismiss: {
            // After the sheet is gone, so the thread isn't popped from under it.
            if hasLeft { onLeft() }
        }) {
            if let chat = currentChat {
                ChatInfoView(
                    chat: chat,
                    sharedThreadStyle: chat.threadStyle,
                    isLeaving: $isLeaving,
                    onLeaving: clearTyping,
                    onLeft: {
                        hasLeft = true
                        showInfo = false
                        mediaOutbox.unstageAll(chatId: chatId)
                    },
                    onSaveFailedAfterClose: { errorMessage = $0 }
                )
            }
        }
        .overlayPreferenceValue(MessageMenuAnchorKey.self) { anchors in
            GeometryReader { geometry in
                // By id, so opening on another message while one closes does not slide the menu over.
                ForEach(reactionTarget.map { [$0] } ?? []) { target in
                    messageMenu(
                        for: target,
                        messageFrame: MessageMenuPlacement.visiblePart(
                            of: anchors.message.map { geometry[$0] },
                            in: anchors.viewport.map { geometry[$0] }
                        ),
                        containerSize: geometry.size
                    )
                }
            }
            // Only the menu: the thread itself must not animate along.
            .animation(
                MessageMenuTransition.animation(isOpening: reactionTarget != nil),
                value: reactionTarget?.id
            )
        }
        .sheet(isPresented: $showPins, onDismiss: {
            pinIdToOpen = pickedPinId
            pickedPinId = nil
        }) {
            PinnedMessagesView(
                items: pinnedItems,
                canUnpin: canChangePins,
                onOpen: {
                    pickedPinId = $0
                    showPins = false
                },
                onUnpin: { setPinned(false, messageId: $0) }
            )
        }
        .sheet(item: $openList) { list in
            NavigationStack {
                SharedListView(chatId: chatId, list: list)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { openList = nil }
                        }
                    }
            }
        }
        .sheet(item: $reportTarget) { ReportView(target: $0) }
        .onChange(of: blockedUid) { _, blocked in
            // The message box is gone, so a recording can't be sent or cancelled.
            if blocked != nil {
                cancelRecording()
                isAttaching = false
            }
        }
        .modifier(EmojiReactionKeyboard(target: $emojiReactionTarget) { applyReaction($0, to: $1) })
        .sheet(item: $selectTextTarget) { message in
            MessageTextSelectionView(text: MessageHelpers.copyableText(for: message) ?? "")
        }
        .sheet(item: $editDraft) { draft in
            MessageEditView(draft: draft) { saveEdit(of: draft.message, newText: $0, effect: $1) }
        }
        .sheet(isPresented: $showPollComposer) {
            PollComposerView(draft: pollDraft, onSend: sendPoll, onCancel: { pollDraft = PollDraft() })
        }
        .sheet(isPresented: Binding(
            get: { pollVotesTargetId != nil },
            set: { if !$0 { pollVotesTargetId = nil } }
        )) {
            if let poll = messages.first(where: { $0.id == pollVotesTargetId }),
               let results = PollMessage.results(for: poll, currentUid: appSession.auth.userId ?? "") {
                PollVotesView(results: results) { displayName(for: $0) ?? "Family" }
                    // Voters who left the group aren't in memberIds.
                    .task(id: poll.pollVotes.count) {
                        await appSession.prefetchProfiles(uids: Set(poll.pollVotes.keys))
                    }
            }
        }
        .modifier(GameSheetPresenter(
            openGame: $openGame, chatId: chatId, feed: gameFeed, follower: gameFollower,
            repository: repository, gameRepository: gameRepository,
            name: { displayName(for: $0) },
            avatar: { gameAvatar(for: $0) }
        ))
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: $advancedDraft) { advanced in
            AdvancedComposerView(
                draft: advanced.text,
                effect: advanced.effect,
                mentionCandidates: mentionCandidates,
                plainMentions: composer.plainMentions,
                onChange: advancedDraftChanged,
                onSend: sendAdvanced,
                onClose: advancedComposerClosed
            )
        }
        .confirmationDialog(
            "Delete for everyone?",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible,
            presenting: deleteTarget
        ) { message in
            Button("Delete", role: .destructive) {
                deleteForEveryone(message)
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { message in
            Text(deletionText(for: message))
        }
        .fullScreenCover(item: $viewerTarget) { target in
            MediaViewer(target: target)
        }
        .alert("Microphone Access Needed", isPresented: $showMicDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To record voice messages, allow Yak Yak to use the microphone in Settings.")
        }
        .alert(inspector?.tapback.emoji ?? "Reactions", isPresented: Binding(
            get: { inspector != nil },
            set: { if !$0 { inspector = nil } }
        )) {
            Button("OK", role: .cancel) { inspector = nil }
        } message: {
            Text(TapbackLogic.inspectorText(userIds: inspector?.userIds ?? [], names: memberNames))
        }
        .onChange(of: showsAccessLost) { _, lost in
            if lost { closeEverythingOpen() }
        }
        .onChange(of: appSession.auth.userId) { _, _ in
            loadLocalThreadStyle()
        }
        .task {
            loadLocalThreadStyle()
            VoicePlayer.shared.setThread(chatId: chatId, currentUid: appSession.auth.userId ?? "")
            // First: marking the chat read moves on what was read.
            noteUnread()
            startListening()
            markRead()
        }
        .onChange(of: scenePhase) { _, phase in
            effects.isPaused = phase != .active
            guard phase == .active else { return }
            noteUnread()
            markRead()
        }
        .onAppear {
            ActiveChatTracker.shared.viewingChatId = chatId
            openedAt = Date()
        }
        .onDisappear {
            chatListener?.remove()
            typingListener?.remove()
            pinsListener?.remove()
            joinRequestsListener?.remove()
            messagePager?.stop()
            surpriseWatch.stop()
            mediaOutbox.stopWatchingDelivery(chatId: chatId)
            quotedOriginals.stop()
            effects.stop()
            // On iPad, switching chats can show the next one before this one goes away.
            if ActiveChatTracker.shared.viewingChatId == chatId {
                ActiveChatTracker.shared.viewingChatId = nil
            }
            clearTyping()
            // Leaving the chat discards an unsent recording and stops its playback.
            cancelRecording()
            VoicePlayer.shared.leaveThread(chatId: chatId)
        }
        .onReceive(typingTicker) { date in
            updateTypingNow(date)
            surpriseWatch.tick(now: date, memberIds: currentChat?.memberIds ?? [])
        }
    }

    /// Takes the place of the composer once the user can't use this chat any more.
    private var accessLostNotice: some View {
        Text("You're no longer in this chat, so you can't send or get messages here.")
            .font(.subheadline)
            .foregroundStyle(captionStyle)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding()
            .background { Rectangle().fill(.bar).ignoresSafeArea(edges: .bottom) }
    }

    /// For small print in the bottom bar, which is outside the message rows.
    private var captionStyle: Color {
        (backgroundPath == nil ? ThreadSurface.plain : .photo).captionStyle
    }

    private func blockedBar(for uid: String) -> some View {
        VStack(spacing: 0) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding([.horizontal, .top])
            }
            BlockedChatBar(name: displayName(for: uid) ?? "this person") {
                errorMessage = nil
                do {
                    try await appSession.setBlocked(false, uid: uid)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .background { Rectangle().fill(.bar).ignoresSafeArea(edges: .bottom) }
    }

    /// Typing and error lines and the composer. Over a background image they get a
    /// see-through bar behind them, and each keeps its own more solid backing to stay readable.
    private var bottomBar: some View {
        VStack(spacing: 0) {
            if let typingText {
                Text(typingText)
                    .font(.caption)
                    .foregroundStyle(captionStyle)
                    .modifier(PhotoChip())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .modifier(PhotoChip())
                    .padding(.horizontal)
            }

            if let voiceHint {
                Text(voiceHint)
                    .font(.footnote)
                    .foregroundStyle(captionStyle)
                    .modifier(PhotoChip())
                    .padding(.horizontal)
                    .transition(.opacity)
            }

            if let replyTargetId {
                ReplyComposerBar(quote: replyQuote(ofId: replyTargetId)) { self.replyTargetId = nil }
            }

            if let draftEffect {
                MessageEffectDraftBar(effect: draftEffect) {
                    self.draftEffect = nil
                    saveDraft()
                }
            }

            if videoRecorder.isActive, !videoRecorder.reachedLimit {
                VideoMessagePreview(recorder: videoRecorder)
            }

            let staged = mediaOutbox.staged(in: chatId)
            // A recording goes out on its own; these wait for the next Send.
            if !staged.isEmpty, !isRecording {
                StagedMediaStrip(items: staged, onRemove: mediaOutbox.unstage)
            }

            let suggestions = isRecording
                ? []
                : MessageMentions.suggestions(for: composer.mentionQuery, people: mentionCandidates)
            if !suggestions.isEmpty {
                MentionSuggestionsView(people: suggestions) { composer.insertMention($0.name) }
            }

            HStack(alignment: .bottom, spacing: 8) {
                ZStack(alignment: .bottom) {
                    // Kept in place (just hidden) while recording so the keyboard and
                    // layout don't jump under a held mic.
                    HStack(alignment: .bottom, spacing: 8) {
                        AttachmentButton(
                            chatId: chatId,
                            showCamera: $showCamera,
                            isPresenting: $isAttaching,
                            hasFormatting: formattedDraft != nil,
                            isStartingGame: isStartingGame,
                            onPicked: stagePicked,
                            onCaptured: sendCaptured,
                            onGif: sendGif,
                            onPoll: { showPollComposer = true },
                            onGame: startGame,
                            onFormat: openAdvancedComposer,
                            onError: { errorMessage = $0 }
                        )
                        ComposerTextField(
                            text: $draft, controller: composer, mentionPeople: mentionCandidates,
                            onPastePhotos: sendPasted
                        )
                            .onChange(of: draft) { _, value in
                                handleDraftChange(value)
                            }
                    }
                    .opacity(isRecording ? 0 : 1)
                    .allowsHitTesting(!isRecording)
                    .accessibilityHidden(isRecording)
                    if recorder.isActive {
                        VoiceRecordingBar(
                            recorder: recorder,
                            isHolding: holdActive,
                            slideOffset: holdOffset,
                            slideThreshold: Self.slideToCancelDistance,
                            onCancel: cancelRecording,
                            onResume: { recorder.resume() }
                        )
                    }
                    if videoRecorder.isActive {
                        VideoRecordingBar(
                            recorder: videoRecorder,
                            isHolding: videoHoldActive,
                            slideOffset: videoHoldOffset,
                            slideThreshold: Self.slideToCancelDistance,
                            onCancel: cancelRecording
                        )
                    }
                }
                recordButtons
                Button(action: sendTapped) {
                    SendIcon()
                        .modifier(ComposerButtonBacking(diameter: 30))
                        // Same height as the + and mic icons, so all three line up
                        // with the last line of a tall field.
                        .frame(height: 36)
                }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in openEffectPicker() })
                .accessibilityAction(named: "Send with effect", openEffectPicker)
                .disabled(isRecording
                          ? holdActive || videoHoldActive
                          : staged.isEmpty && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(recorder.isActive ? "Send voice message"
                                    : videoRecorder.isActive ? "Send video message" : "Send")
            }
            .padding(10)
            // The message list gives up space first, so a long draft gets its full height.
            .layoutPriority(1)
        }
        .background { ComposerBarBackground() }
        .onAppear {
            restoreDraft()
            restoreFailedReplies()
        }
        .onChange(of: replyTargetId) { _, _ in saveDraft() }
        .onChange(of: composer.madePlainCount) { _, _ in saveDraft() }
        .sheet(item: $effectPickerDraft) { picked in
            MessageEffectPicker(
                text: picked.text, effect: picked.effect, bubbleColorHex: appSession.profile?.avatarColor,
                bubbleTextColorHex: appSession.profile?.bubbleTextColor, onSend: sendWithEffect
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .notificationReplyFailed)) { _ in
            restoreFailedReplies()
        }
        .onChange(of: advancedDraft == nil) { _, isClosed in
            if isClosed { restoreFailedReplies() }
        }
    }

    /// Mic and video button, or the one button for both that can be chosen in Settings > Labs.
    @ViewBuilder
    private var recordButtons: some View {
        if usesRecordPicker {
            if !isRecording || holdActive || videoHoldActive {
                RecordPickerButton(
                    mode: liveMode ? .holdToRecord : .tapToggle,
                    isHolding: holdActive || videoHoldActive,
                    onOpen: { voiceHint = nil },
                    onStart: { choice, isHold in
                        switch choice {
                        case .voice: startRecording(hold: isHold)
                        case .video: startVideoMessage(isHold: isHold)
                        }
                    },
                    // Only the one that is being recorded reacts to these.
                    onHoldChanged: {
                        holdChanged($0)
                        videoHoldChanged($0)
                    },
                    onHoldEnded: {
                        holdEnded()
                        videoHoldEnded()
                    },
                    onHoldInterrupted: {
                        holdInterrupted()
                        videoHoldInterrupted()
                    },
                    onHint: { showVoiceHint(Self.pickerHoldHint) }
                )
            }
        } else {
            separateRecordButtons
        }
    }

    @ViewBuilder
    private var separateRecordButtons: some View {
        // Left of the mic, so the mic and Send stay where they always were.
        if VideoMessageRecorder.isAvailable, !isRecording || videoHoldActive {
            VideoMessageButton(
                mode: liveMode ? .holdToRecord : .tapToggle,
                isHolding: videoHoldActive,
                onStart: startVideoMessage,
                onHoldChanged: videoHoldChanged,
                onHoldEnded: videoHoldEnded,
                onHoldInterrupted: videoHoldInterrupted,
                onReady: { showVoiceHint(videoHoldHint) }
            )
        }
        if !isRecording || holdActive || videoHoldActive {
            RecordButton(
                mode: liveMode ? .holdToRecord : .tapToggle,
                systemImage: "mic.fill",
                label: "Record voice message",
                isHolding: holdActive,
                onTap: { startRecording(hold: false) },
                onHoldBegan: { startRecording(hold: true) },
                onHoldChanged: holdChanged,
                onHoldEnded: holdEnded,
                onHoldInterrupted: holdInterrupted
            )
            // Still takes up its room, so a held video button stays under the finger.
            .opacity(videoRecorder.isActive ? 0 : 1)
            .allowsHitTesting(!videoRecorder.isActive)
            .accessibilityHidden(videoRecorder.isActive)
        }
    }

    /// Reactions and actions for the long-pressed message.
    private func messageMenu(
        for reactionTarget: Message, messageFrame: CGRect?, containerSize: CGSize
    ) -> some View {
        let copyableText = MessageHelpers.copyableText(for: reactionTarget)
        return TapbackPickerOverlay(
            containerSize: containerSize,
            messageFrame: messageFrame,
            alignsTrailing: threadStyle == .bubbles && reactionTarget.senderId == appSession.auth.userId,
            current: reactionTarget.tapbacks[appSession.auth.userId ?? ""],
            reactionCounts: appSession.profile?.reactionCounts ?? [:],
            canReact: blockedUid == nil,
            onPick: { tapback in
                applyReaction(tapback, to: reactionTarget)
                self.reactionTarget = nil
            },
            onMore: {
                self.reactionTarget = nil
                emojiReactionTarget = reactionTarget
            },
            onReply: blockedUid == nil && MessageReply.canReply(to: reactionTarget)
                ? {
                    self.reactionTarget = nil
                    startReply(to: reactionTarget)
                }
                : nil,
            onCopy: copyableText.map { text in
                {
                    UIPasteboard.general.string = text
                    self.reactionTarget = nil
                }
            },
            onSelectText: copyableText.map { _ in
                {
                    self.reactionTarget = nil
                    selectTextTarget = reactionTarget
                }
            },
            onTogglePin: canChangePins && MessagePins.canPin(reactionTarget)
                ? {
                    self.reactionTarget = nil
                    setPinned(!isPinned(reactionTarget.id), messageId: reactionTarget.id)
                }
                : nil,
            isPinned: isPinned(reactionTarget.id),
            onToggleBookmark: bookmarkAction(for: reactionTarget),
            isBookmarked: appSession.isBookmarked(reactionTarget.id),
            onEdit: blockedUid == nil && MessageEditing.canEdit(reactionTarget, currentUid: appSession.auth.userId)
                ? {
                    self.reactionTarget = nil
                    editDraft = MessageEditDraft(
                        message: reactionTarget,
                        text: MessageHelpers.richText(for: reactionTarget),
                        effect: reactionTarget.effect
                    )
                }
                : nil,
            onDelete: MessageDeletion.canDelete(reactionTarget, currentUid: appSession.auth.userId)
                ? {
                    self.reactionTarget = nil
                    deleteTarget = reactionTarget
                }
                : nil,
            onReport: ModerationLogic.canReport(reactionTarget, currentUid: appSession.auth.userId)
                ? {
                    self.reactionTarget = nil
                    reportTarget = ReportTarget(
                        chatId: chatId,
                        uid: reactionTarget.senderId,
                        name: displayName(for: reactionTarget.senderId) ?? "this person",
                        messageId: reactionTarget.id
                    )
                }
                : nil,
            onDismiss: { self.reactionTarget = nil }
        )
    }

    private func loadLocalThreadStyle() {
        localThreadStyle = ThreadStyleStore.load(chatId: chatId, uid: appSession.auth.userId)
    }

    /// Shows the current background, trying again until it downloads. A replaced one stays up
    /// until then.
    private func loadBackground() async {
        guard let path = backgroundPath else {
            backgroundImage = nil
            backgroundArea = nil
            if chat != nil { ChatBackgroundStore.shared.removeFiles(chatId: chatId) }
            return
        }
        var delay = 5
        while !Task.isCancelled {
            if let image = await ChatBackgroundStore.shared.image(for: path, chatId: chatId) {
                if !Task.isCancelled {
                    backgroundArea = currentChat?.backgroundArea
                    backgroundImage = image
                }
                return
            }
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 60)
        }
    }

    private func withDividers<Row: View>(
        day: Date?, isFirstUnread: Bool = false, surprise: [ChatSurprise.Line] = [], dayStarts: Set<String> = [],
        @ViewBuilder row: () -> Row
    ) -> some View {
        ThreadRow(
            day: day, isFirstUnread: isFirstUnread, lines: surprise, dayStarts: dayStarts,
            names: surprise.isEmpty ? [:] : knownNames, now: typingNow, spacing: threadStyle.rowSpacing, row: row
        )
    }

    @ViewBuilder
    private func messageRow(
        for message: Message,
        startsRun: Bool,
        onOpenOriginal: @escaping () -> Void
    ) -> some View {
        let tombstoneText = message.isDeleted
            ? MessageDeletion.tombstoneText(for: message, names: knownNames)
            : nil
        let onLongPress = {
            guard !accessLost, MessageDeletion.canReact(to: message) else { return }
            reactionTarget = message
        }
        let onInspect: (TapbackAggregate) -> Void = { inspector = $0 }
        let onOpenMedia = {
            VoicePlayer.shared.pause()
            viewerTarget = MediaViewerTarget(message: message)
        }
        let pollResults = message.isPoll
            ? PollMessage.results(for: message, currentUid: appSession.auth.userId ?? "")
            : nil
        let gameCard = message.liveGame.map { gameId, mode in
            GameCardInfo(
                mode: mode,
                state: GameCardState(gameFollower.games[gameId], mode: mode, uid: appSession.auth.userId ?? "") {
                    displayName(for: $0)
                },
                onOpen: { if !accessLost { openGame = OpenGame(gameId: gameId, mode: mode) } }
            )
        }
        let canVote = !accessLost && blockedUid == nil
        let onVote: (Int) -> Void = { vote(for: $0, in: message) }
        if message.isSystem {
            SystemMessageRow(
                text: MessageHelpers.previewText(for: message),
                systemImage: message.type == .listChange ? "checklist" : nil,
                onOpen: accessLost ? nil : message.list.map { list in { openList = list } }
            )
        } else if threadStyle == .bubbles {
            MessageBubbleView(
                message: message,
                isOutgoing: message.senderId == appSession.auth.userId,
                senderName: senderName(for: message),
                showSenderName: chat?.isGroup == true && message.senderId != appSession.auth.userId,
                now: typingNow,
                senderAvatar: senderAvatar(for: message),
                statusText: statusText(for: message),
                currentUid: appSession.auth.userId ?? "",
                names: memberNames,
                tombstoneText: tombstoneText,
                bubbleColorHex: bubbleColorHex(for: message),
                bubbleTextColorHex: appSession.profile(for: message.senderId)?.bubbleTextColor,
                replyQuote: message.replyToId.map(replyQuote(ofId:)),
                onOpenOriginal: onOpenOriginal,
                pollResults: pollResults,
                canVote: canVote,
                onVote: onVote,
                onShowVotes: { pollVotesTargetId = message.id },
                gameCard: gameCard,
                onLongPress: onLongPress,
                onInspect: onInspect,
                onOpenMedia: onOpenMedia,
                effects: effects
            )
        } else {
            StyledMessageRow(
                style: threadStyle,
                message: message,
                senderName: senderName(for: message),
                senderAvatar: rowAvatar(for: message),
                startsRun: startsRun,
                now: typingNow,
                statusText: statusText(for: message),
                currentUid: appSession.auth.userId ?? "",
                tombstoneText: tombstoneText,
                replyQuote: message.replyToId.map(replyQuote(ofId:)),
                onOpenOriginal: onOpenOriginal,
                pollResults: pollResults,
                canVote: canVote,
                onVote: onVote,
                onShowVotes: { pollVotesTargetId = message.id },
                gameCard: gameCard,
                onLongPress: onLongPress,
                onInspect: onInspect,
                onOpenMedia: onOpenMedia,
                effects: effects
            )
        }
    }

    /// The first pending photo/video is spaced like the sent message it will become.
    private func pendingMediaTopSpacing(for item: PendingMedia) -> CGFloat {
        guard item.id == pendingMedia.first?.id,
              let uid = appSession.auth.userId,
              ThreadGrouping.changesSender(from: messages.last, to: uid)
        else { return 0 }
        return threadStyle.senderChangeSpacing
    }

    /// Pending photos/videos line up with the current user's own rows in each style.
    private var pendingMediaLeadingInset: CGFloat? {
        switch threadStyle {
        case .bubbles: return nil
        case .leftAligned:
            return StyledMessageRow.leftAlignedAvatarSize + StyledMessageRow.leftAlignedGutter
                + StyledMessageRow.leftAlignedBarInset
        case .compact: return 26 + (backgroundPath == nil ? 0 : StyledMessageRow.compactPanelInset)
        case .notes, .stickyNote: return 4
        }
    }

    /// Profile color for text bubbles in Bubbles; nil keeps the default colors.
    private func bubbleColorHex(for message: Message) -> String? {
        appSession.profile(for: message.senderId)?.avatarColor
    }

    /// Avatar for every row (own messages too) in the left-aligned styles.
    private func rowAvatar(for message: Message) -> MessageSenderAvatar {
        let profile = appSession.profile(for: message.senderId)
        return MessageSenderAvatar(
            name: senderName(for: message),
            colorHex: profile?.avatarColor ?? AvatarPalette.colors[0],
            photoURL: profile?.photoURL
        )
    }

    /// The name to show in this chat, or nil when it isn't known yet.
    private func displayName(for uid: String) -> String? {
        appSession.name(for: uid, in: currentChat)
    }

    private var memberNames: [String: String] {
        Dictionary(uniqueKeysWithValues: (chat?.memberIds ?? []).map { uid in
            (uid, displayName(for: uid) ?? "Family")
        })
    }

    /// The other people in this group whose name is known, by name.
    private var mentionCandidates: [MentionCandidate] {
        guard let currentChat, currentChat.isGroup else { return [] }
        return currentChat.memberIds
            .filter { $0 != appSession.auth.userId }
            .compactMap { uid in
                guard let profile = appSession.profile(for: uid) else { return nil }
                let name = MessageMentions.trimmed(displayName(for: uid) ?? "")
                return name.isEmpty ? nil : MentionCandidate(profile: profile, shownName: name)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// uid -> display name for people whose name is actually known (no "Family" fallback),
    /// including the current user, for "Message deleted by …".
    private var knownNames: [String: String] {
        var names: [String: String] = [:]
        for uid in chat?.memberIds ?? [] {
            if let name = displayName(for: uid) { names[uid] = name }
        }
        // Deleted messages may come from people who have since left the group.
        for message in messages where message.isDeleted {
            let uid = message.deletedBy ?? message.senderId
            if names[uid] == nil, let name = displayName(for: uid) {
                names[uid] = name
            }
        }
        if let uid = appSession.auth.userId, names[uid] == nil, let name = displayName(for: uid) {
            names[uid] = name
        }
        return names
    }

    private var typingText: String? {
        guard let chat else { return nil }
        let ids = TypingPresence.activeTypistIds(
            typingAt: TypingPresence.combined(typingAt, olderVersions: chat.typingAt),
            excluding: appSession.auth.userId ?? "",
            now: typingNow
        )
        return TypingPresence.indicatorText(names: ids.map { memberNames[$0] ?? "Someone" })
    }

    private func updateTypingNow(_ now: Date) {
        guard TypingPresence.showsChange(
            from: typingNow,
            to: now,
            typingAt: TypingPresence.combined(typingAt, olderVersions: chat?.typingAt ?? [:]),
            excluding: appSession.auth.userId ?? ""
        ) else { return }
        typingNow = now
    }

    private var pendingMedia: [PendingMedia] {
        mediaOutbox.items(for: chatId, excluding: messages)
    }

    private func updateScrollGeometry(_ proxy: ScrollViewProxy, isSettled: Bool = false) {
        let frame = autoScroll.contentFrame
        let viewport = autoScroll.viewportHeight
        guard viewport > 0 else { return }
        if !isSettled, autoScroll.lift.isLifted, !autoScroll.state.isUserManipulating, frame.maxY > viewport + 1 {
            // With the messages pushed up, iOS 26 can report a wrong size for an instant when the
            // thread is redrawn. That is no reason to bring them back.
            DispatchQueue.main.async { updateScrollGeometry(proxy, isSettled: true) }
            return
        }
        let belowRows = Self.listBottomPadding + Self.bottomAnchorHeight
            + (showsJumpToLastRead ? autoScroll.jumpButtonRoom : 0)
        if autoScroll.lift.moved(
            content: frame, viewportHeight: viewport, topInset: autoScroll.topInset, belowRows: belowRows
        ) {
            scrollToBottom(proxy)
        }
        let heightChange = frame.height - (autoScroll.lastContentHeight ?? frame.height)
        autoScroll.lastContentHeight = frame.height
        let action = autoScroll.state.geometryChanged(
            contentHeight: frame.height,
            viewportHeight: viewport,
            distanceFromBottom: frame.maxY - viewport,
            now: Date()
        )
        if action == .scrollNow, heightChange < -1 {
            // Nothing new: rows out of sight above turned out shorter. An animated scroll would
            // lay them out again on its way, and then this starts over.
            if autoScroll.state.beginScrollToBottom(now: Date()) {
                proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
            }
        } else {
            perform(action, proxy: proxy)
        }
        autoScroll.contentMoved(heightChanged: abs(heightChange) > 1, proxy: proxy)
        if autoScroll.state.shouldLoadOlder(contentMinY: frame.minY) { messagePager?.loadOlder() }
        checkLastReadPosition()
        checkNewestRowIsShown(proxy)
    }

    /// The first messages are in: show the newest ones right away. The list was laid out empty
    /// before, so it would start at the top and pass every message on its way down.
    private func openAtBottom(_ proxy: ScrollViewProxy) {
        autoScroll.opened(now: Date())
        guard autoScroll.state.isAtBottom, !autoScroll.state.jumpInFlight,
              autoScroll.state.beginScrollToBottom(now: Date()) else { return }
        proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
        autoScroll.finishScrollToBottom { proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
    }

    /// Redraws the list if it rests at the bottom without its newest row. When rows change height
    /// while it is on its way there, the lazy stack can lay out none of them, and the thread stays
    /// blank until it is touched (#261).
    private func checkNewestRowIsShown(_ proxy: ScrollViewProxy) {
        autoScroll.whenResting {
            guard let newest = pendingMedia.last?.rowId ?? messages.last?.id,
                  autoScroll.isMissingAtBottom(newest) else { return false }
            listGeneration += 1
            DispatchQueue.main.async {
                guard autoScroll.state.beginScrollToBottom(now: Date()) else { return }
                proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
            }
            return true
        }
    }

    /// Older messages were added above: keep what is on screen where it was.
    private func keepPlace(_ proxy: ScrollViewProxy) {
        if autoScroll.state.isAtBottom, autoScroll.state.distanceFromBottom > ChatAutoScroll.bottomTolerance {
            // On its way to the bottom.
            proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
        } else {
            autoScroll.keepPlace(proxy)
        }
    }

    /// New or changed rows: scroll if any of them is below the visible area.
    private func rowsChanged(_ ids: [String], proxy: ScrollViewProxy) {
        checkNewestRowIsShown(proxy)
        let orderedIds = messages.map(\.id) + pendingMedia.map(\.rowId)
        // With the messages pushed up, a new one lands in the empty space.
        let arrivedInSpace = autoScroll.lift.newestChanged(to: pendingMedia.last?.id ?? messages.last?.id)
        guard arrivedInSpace || ChatAutoScroll.hasChangesBelowFold(
            changedIds: ids,
            orderedIds: orderedIds,
            rowBelowFold: autoScroll.rowBelowFold
        ) else { return }
        perform(autoScroll.state.newInformationBelowFold(now: Date()), proxy: proxy)
    }

    /// A laid-out row moved or resized. A row that grew while partly below the fold
    /// (photo finished loading, reaction or status line added) is new information below the fold.
    private func rowGeometryChanged(id: String, fold: ChatRowFold, proxy: ScrollViewProxy) {
        let previousHeight = autoScroll.rowHeights[id]
        autoScroll.rowBelowFold[id] = fold.belowFold
        autoScroll.rowHeights[id] = fold.height
        guard let previousHeight, fold.height > previousHeight + 1, fold.belowFold else { return }
        // A link's card that loads while someone reads older messages is nothing new. Reactions
        // and edits on such a message still count: they come through `rowsChanged`.
        if !autoScroll.state.isAtBottom, let message = messages.first(where: { $0.id == id }),
           LinkPreviewRules.url(in: MessageHelpers.richText(for: message).text) != nil { return }
        perform(autoScroll.state.newInformationBelowFold(now: Date()), proxy: proxy)
    }

    /// Messages whose read-receipt / delivery line changed between two chat snapshots.
    /// Only recent messages can show a status line, so only those are compared.
    private func statusChangedIds(oldChat: Chat?, newChat: Chat?) -> [String] {
        guard let oldChat, let newChat else { return [] }
        let uid = appSession.auth.userId ?? ""
        let names = memberNames
        return messages.suffix(50).compactMap { message in
            let before = ReadReceiptLogic.statusText(for: message, messages: messages, chat: oldChat, currentUid: uid, names: names)
            let after = ReadReceiptLogic.statusText(for: message, messages: messages, chat: newChat, currentUid: uid, names: names)
            return before == after ? nil : message.id
        }
    }

    /// Carries out an auto-scroll decision from `ChatAutoScroll`.
    private func perform(_ action: ChatAutoScroll.Action, proxy: ScrollViewProxy) {
        switch action {
        case .none:
            break
        case .scrollNow:
            autoScroll.cancelDelayedScroll()
            scrollToBottom(proxy)
        case .scrollAt(let deadline):
            scheduleDelayedScroll(at: deadline, proxy: proxy)
        }
    }

    /// One delayed scroll at a time; a newer deadline (the user touched again) replaces it.
    /// When it fires, `ChatAutoScroll` re-checks touching / the 20 s grace before anything scrolls.
    private func scheduleDelayedScroll(at deadline: Date, proxy: ScrollViewProxy) {
        if autoScroll.delayedScrollDeadline == deadline, autoScroll.delayedScrollTask != nil { return }
        autoScroll.cancelDelayedScroll()
        autoScroll.delayedScrollDeadline = deadline
        let tracker = autoScroll
        tracker.delayedScrollTask = Task { @MainActor in
            let delay = max(0, deadline.timeIntervalSinceNow)
            try? await Task.sleep(for: .milliseconds(Int((delay * 1000).rounded(.up))))
            guard !Task.isCancelled, tracker.delayedScrollDeadline == deadline else { return }
            tracker.delayedScrollTask = nil
            tracker.delayedScrollDeadline = nil
            perform(tracker.state.delayElapsed(now: Date()), proxy: proxy)
        }
    }

    /// Scrolls after the current layout pass so newly added rows are measured first.
    /// Multiple requests in the same run-loop turn collapse into one scroll.
    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        guard !autoScroll.scrollScheduled else { return }
        autoScroll.scrollScheduled = true
        DispatchQueue.main.async {
            autoScroll.scrollScheduled = false
            // The user may have grabbed the list in the meantime: hold it until they let go.
            guard autoScroll.state.beginScrollToBottom(now: Date()) else { return }
            withAnimation(autoScroll.scrollAnimation(now: Date())) {
                proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
            }
            autoScroll.finishScrollToBottom { proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
        }
    }

    // MARK: Replies

    private func replyQuote(ofId id: String) -> ReplyQuote {
        let original = messages.first { $0.id == id } ?? quotedOriginals.messages[id]
        if original == nil, !quotedOriginals.missingIds.contains(id) {
            return ReplyQuote(originalId: id, text: MessageReply.loadingLabel)
        }
        let profile = original.flatMap { appSession.profile(for: $0.senderId) }
        return MessageReply.quote(
            of: original,
            senderName: original.flatMap { displayName(for: $0.senderId) } ?? "Family",
            senderColorHex: profile?.avatarColor,
            isHidden: original.map(effects.isHidden) ?? false
        )
    }

    private func startReply(to message: Message) {
        // It may have been deleted while the menu was open.
        guard messages.contains(where: { $0.id == message.id && MessageReply.canReply(to: $0) }) else { return }
        replyTargetId = message.id
        if !isRecording { composer.focus() }
    }

    /// The message to reply to, for what is being sent now. Whatever is sent next is not a reply.
    private func takeReplyTarget() -> String? {
        defer { replyTargetId = nil }
        return replyTargetId
    }

    /// Sending failed and the draft is back: so is the reply, unless another was started.
    private func restoreReplyTarget(_ id: String?) {
        guard replyTargetId == nil, let id,
              messages.contains(where: { $0.id == id && MessageReply.canReply(to: $0) }) else { return }
        replyTargetId = id
    }

    /// Scrolls to the message `reply` quotes.
    private func jumpToOriginal(of reply: Message, proxy: ScrollViewProxy) {
        guard let id = reply.replyToId else { return }
        jump(to: id, proxy: proxy)
    }

    /// Scrolls to a message, loading back to it first, and highlights it for a moment.
    /// - Parameter waitsForChat: The chat may just have been opened and have no messages yet.
    private func jump(to id: String, waitsForChat: Bool = false, proxy: ScrollViewProxy) {
        jumpTask?.cancel()
        _ = autoScroll.state.endJump(now: Date())
        highlightedMessageId = nil
        jumpTask = Task { @MainActor in
            let isLoaded = await loadOlder(waitsForChat: waitsForChat) { messages.contains { $0.id == id } }
            guard isLoaded else { return }
            await land(on: id, anchor: .center, highlights: true, proxy: proxy)
        }
    }

    /// Scrolls to a loaded message and stays there until the list has settled.
    private func land(on id: String, anchor: UnitPoint, highlights: Bool, proxy: ScrollViewProxy) async {
        autoScroll.cancelDelayedScroll()
        if autoScroll.lift.isLifted {
            // Back to the normal place first, or a message near the end could stop in the empty space.
            scrollToBottom(proxy)
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, !autoScroll.state.isUserManipulating else { return }
        }
        autoScroll.state.beginJump(now: Date())
        scrollToMessage(id, anchor: anchor, proxy: proxy)
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        // Rows far away are only measured on the way there, so the first scroll can end a
        // bit off. Leave it if the user has taken over.
        if autoScroll.state.jumpInFlight { scrollToMessage(id, anchor: anchor, proxy: proxy) }
        if highlights { highlightedMessageId = id }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        // Next to a very long message the list can be far off, and stay there when it is asked
        // for the same place again. Going by way of what it has laid out gets it closer.
        for attempt in 0..<8 {
            guard autoScroll.state.jumpInFlight, !isInPlace(id) else { break }
            stepTowards(id, proxy: proxy)
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            guard autoScroll.state.jumpInFlight else { break }
            // Asking for it before it is laid out can undo the step, but is quicker from far away.
            if autoScroll.rowFrames[id] == nil, attempt % 2 == 0 { continue }
            scroll(to: id, anchor: anchor, proxy: proxy)
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
        }
        perform(autoScroll.state.endJump(now: Date()), proxy: proxy)
        messagePager?.insertHeldPage()
        guard highlights else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }
        highlightedMessageId = nil
    }

    /// Loads older pages until `isLoaded`. False when it never gets there or the user starts
    /// scrolling in the meantime.
    private func loadOlder(waitsForChat: Bool = false, until isLoaded: () -> Bool) async -> Bool {
        if isLoaded() { return true }
        var loadedCount = messages.count
        var lastProgress = Date()
        while !isLoaded() {
            guard hasOlderMessages || waitsForChat, Date().timeIntervalSince(lastProgress) < 10 else { return false }
            messagePager?.loadOlder()
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, !autoScroll.state.isUserManipulating else { return false }
            if messages.count != loadedCount {
                loadedCount = messages.count
                lastProgress = Date()
            }
        }
        // Let the new rows get into the list first.
        try? await Task.sleep(for: .milliseconds(100))
        return !Task.isCancelled && !autoScroll.state.isUserManipulating
    }

    private func scrollToMessage(_ id: String, anchor: UnitPoint, proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.3)) {
            scroll(to: id, anchor: anchor, proxy: proxy)
        }
    }

    private func scroll(to id: String, anchor: UnitPoint, proxy: ScrollViewProxy) {
        // Until a message is laid out the list only knows its segment. `land` scrolls again
        // once it is.
        if autoScroll.rowFrames[id] == nil, let segmentId = autoScroll.segments.segmentId(of: id) {
            proxy.scrollTo(segmentId, anchor: anchor)
            return
        }
        // A message taller than the screen starts at its top.
        proxy.scrollTo(id, anchor: isTall(id) ? .top : anchor)
    }

    /// Scrolls to the edge of the laid-out message nearest to `id`, so that the ones next to it
    /// on that side are laid out too.
    private func stepTowards(_ id: String, proxy: ScrollViewProxy) {
        guard let target = messages.firstIndex(where: { $0.id == id }) else { return }
        let laidOut = messages.indices.filter { $0 != target && autoScroll.rowFrames[messages[$0].id] != nil }
        guard let nearest = laidOut.min(by: { abs($0 - target) < abs($1 - target) }),
              let height = autoScroll.rowFrames[messages[nearest].id]?.height else { return }
        let viewport = autoScroll.viewportHeight
        let room = viewport - height
        guard abs(room) > 1 else { return }
        // That edge in the middle of the screen.
        let minY = viewport / 2 - (nearest < target ? height : 0)
        proxy.scrollTo(messages[nearest].id, anchor: UnitPoint(x: 0.5, y: minY / room))
    }

    /// Whether a jump to the message has arrived: all of it is on screen, or its top if it is
    /// taller than that.
    private func isInPlace(_ id: String) -> Bool {
        guard let frame = autoScroll.rowFrames[id] else { return false }
        if isTall(id) { return abs(frame.minY) <= 1 }
        return frame.minY >= -1 && frame.maxY <= autoScroll.viewportHeight + 1
    }

    private func isTall(_ id: String) -> Bool {
        (autoScroll.rowFrames[id]?.height ?? 0) > autoScroll.viewportHeight
    }

    // MARK: Last read message

    /// The user opened the thread or came back to the app. Call before `markRead`, which moves
    /// on what was read.
    private func noteUnread() {
        guard let uid = appSession.auth.userId, let currentChat else { return }
        // The thread's own copy stops updating while it is off screen.
        let listed = appSession.chatList.first { $0.id == chatId }
        let marked = [currentChat, listed].compactMap { $0?.lastReadAt[uid] }.max()
        let readAt = [marked, appSession.unfinishedReadAt[chatId]].compactMap { $0 }.min()
        hasNotedUnread = true
        effects.opened(readAt: marked, currentUid: uid)
        unreadJump.cameBack(readAt: readAt, now: Date())
        // The loaded messages can be from before the app was in the background.
        updateUnreadJump(isConfirmed: false)
    }

    private func updateUnreadJump(isConfirmed: Bool) {
        guard let uid = appSession.auth.userId else { return }
        var next = unreadJump
        next.messagesChanged(messages, hasOlder: hasOlderMessages, currentUid: uid, isConfirmed: isConfirmed)
        if next != unreadJump { unreadJump = next }
        appSession.unfinishedReadAt[chatId] = unreadJump.unfinishedReadAt
        checkLastReadPosition()
    }

    /// Shows or hides the button. Runs on every scroll frame.
    private func checkLastReadPosition() {
        guard unreadJump.isWaiting else { return }
        // Scrolled up to it, maybe just past it. Not when missed messages were just added below
        // it and the list goes to the bottom once the user lets go.
        if autoScroll.state.isUserManipulating, !autoScroll.state.isHeadedToBottom,
           unreadJump.isOnScreen(rowFrames: autoScroll.rowFrames, viewportHeight: autoScroll.viewportHeight) {
            lastReadSeen()
            return
        }
        // Other than that only where the list comes to rest counts: a thread that opens, or gets
        // new messages, passes other places on its way to the bottom.
        autoScroll.whenSettled(isReady: isListInPlace) { isInPlace in
            guard unreadJump.isWaiting else { return }
            if isInPlace, autoScroll.state.isAtBottom {
                autoScroll.dropStaleFrames(orderedIds: messages.map(\.id))
            }
            switch unreadJump.position(
                orderedIds: messages.map(\.id),
                rowFrames: autoScroll.rowFrames,
                viewportHeight: autoScroll.viewportHeight
            ) {
            case .above: showsJumpToLastRead = true
            // Seen for good, so only where the list is meant to be.
            case .onScreen where isInPlace: lastReadSeen()
            case .below: showsJumpToLastRead = false
            case .onScreen, .unknown: return
            }
            if unreadJump.isWaiting, !unreadJump.isPlaced { unreadJump.placed() }
            appSession.unfinishedReadAt[chatId] = unreadJump.unfinishedReadAt
        }
    }

    /// The list isn't on its way anywhere, and the newest message is laid out if it should be.
    private func isListInPlace() -> Bool {
        let state = autoScroll.state
        guard !state.isHeadedToBottom, !state.jumpInFlight, !autoScroll.scrollScheduled else { return false }
        // Pushed up, the newest one can be off the top.
        guard state.isAtBottom, !autoScroll.lift.isLifted, pendingMedia.isEmpty,
              let last = messages.last else { return true }
        return autoScroll.rowFrames[last.id] != nil
    }

    private func lastReadSeen() {
        unreadJump.visited()
        showsJumpToLastRead = false
        appSession.unfinishedReadAt[chatId] = unreadJump.unfinishedReadAt
    }

    /// Scrolls to where the user left off, loading back to it first.
    private func jumpToLastRead(proxy: ScrollViewProxy) {
        jumpTask?.cancel()
        _ = autoScroll.state.endJump(now: Date())
        highlightedMessageId = nil
        isFindingLastRead = true
        jumpTask = Task { @MainActor in
            let isLoaded = await loadOlder { unreadJump.spot?.isLoaded == true }
            isFindingLastRead = false
            guard isLoaded, let spot = unreadJump.spot else { return }
            // A bit down the screen, so the last read message shows above it.
            await land(on: spot.firstUnreadId, anchor: UnitPoint(x: 0.5, y: 0.3), highlights: false, proxy: proxy)
        }
    }

    @ViewBuilder
    private var joinRequestsBar: some View {
        let waiting = joinRequests.filter { currentChat?.memberIds.contains($0) == false }
        if !waiting.isEmpty, !showsAccessLost {
            JoinRequestsBar(names: waiting.map { displayName(for: $0) ?? "Someone" }) {
                showInfo = true
            }
        }
    }

    // MARK: Pinned messages

    /// Like the message box, pins can't be changed in a 1:1 chat with someone you blocked.
    private var canChangePins: Bool {
        !accessLost && blockedUid == nil
    }

    private var pinnedItems: [PinnedItem] {
        MessagePins.shown(pins) { id in
            messages.first { $0.id == id } ?? quotedOriginals.messages[id]
        }.map { pin in
            PinnedItem(
                id: pin.id,
                quote: replyQuote(ofId: pin.id),
                pinnedByText: MessagePins.pinnedByText(
                    uid: pin.pinnedBy,
                    currentUid: appSession.auth.userId,
                    name: displayName(for: pin.pinnedBy)
                )
            )
        }
    }

    @ViewBuilder
    private var pinnedBar: some View {
        let items = pinnedItems
        if let newest = items.first {
            PinnedMessageBar(
                quote: newest.quote,
                count: items.count,
                onTap: {
                    if items.count == 1 {
                        pinIdToOpen = newest.id
                    } else {
                        showPins = true
                    }
                },
                onUnpin: canChangePins && items.count == 1 ? { setPinned(false, messageId: newest.id) } : nil
            )
        }
    }

    private func isPinned(_ messageId: String) -> Bool {
        pins.contains { $0.id == messageId }
    }

    private func setPinned(_ pinned: Bool, messageId: String) {
        guard canChangePins, let uid = appSession.auth.userId else { return }
        errorMessage = nil
        Task {
            do {
                try await repository.setPinned(pinned, chatId: chatId, messageId: messageId, uid: uid)
            } catch {
                errorMessage = "Couldn't \(pinned ? "pin" : "unpin") that message."
            }
        }
    }

    /// nil for messages that can't be bookmarked. Works in a blocked chat too: nobody else sees it.
    private func bookmarkAction(for message: Message) -> (() -> Void)? {
        guard !accessLost, MessageBookmarks.canBookmark(message) else { return nil }
        return {
            reactionTarget = nil
            let bookmarked = !appSession.isBookmarked(message.id)
            errorMessage = nil
            Task {
                do {
                    try await appSession.setBookmarked(bookmarked, messageId: message.id, chatId: chatId)
                } catch {
                    errorMessage = bookmarked ? "Couldn't bookmark that message." : "Couldn't remove that bookmark."
                }
            }
        }
    }

    /// Keeps messages that are quoted or pinned but not loaded with the thread up to date.
    private func watchOriginalsNotLoaded() {
        let ids = MessageReply.originalsNotLoaded(messages)
            .union(MessagePins.messagesNotLoaded(pins, messages: messages))
            // A kept draft can reply to an older message.
            .union(replyTargetId.map { id in messages.contains { $0.id == id } ? [] : [id] } ?? [])
        quotedOriginals.watch(ids) { [repository, chatId] id, onChange in
            let listener = repository.listenToMessage(chatId: chatId, messageId: id, onChange: onChange)
            return { listener.remove() }
        } onChange: { original in
            if original.isDeleted, replyTargetId == original.id { replyTargetId = nil }
            Task { await appSession.prefetchProfiles(uids: [original.senderId]) }
        }
    }

    // MARK: Voice messages

    private func deletionText(for message: Message) -> String {
        if message.gameId != nil {
            return "This removes the game for everyone in this chat. Nobody can play it or see its results after that."
        }
        let isAttachment = message.isMedia || message.isVoice || message.isGif || message.isPoll
        return "This removes the \(isAttachment ? deletionNoun(for: message) : "message") for everyone in this chat."
    }

    private func deletionNoun(for message: Message) -> String {
        if message.isGif { return "GIF" }
        if message.isPoll { return "poll" }
        switch message.type {
        case .video: return "video"
        case .audio: return "voice message"
        default: return "photo"
        }
    }

    /// Mic tapped (tap mode) or pressed (hold mode). Asks for the microphone the first time.
    private func startRecording(hold: Bool) {
        guard !recorder.isActive, videoRecorder.phase == .idle, appSession.auth.userId != nil else { return }
        voiceHint = nil
        switch MicrophonePermission.current {
        case .granted:
            beginRecording(hold: hold)
        case .denied:
            showMicDenied = true
        case .undetermined:
            Task {
                guard await MicrophonePermission.request() else {
                    showMicDenied = true
                    return
                }
                // The permission prompt ended the press; start fresh on the next one.
                if hold {
                    showVoiceHint(voiceHoldHint)
                } else {
                    beginRecording(hold: false)
                }
            }
        }
    }

    private func beginRecording(hold: Bool) {
        do {
            try recorder.start()
            holdActive = hold
            holdOffset = 0
            errorMessage = nil
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } catch {
            holdActive = false
            errorMessage = "Couldn't start recording."
        }
    }

    private func holdChanged(_ translation: CGFloat) {
        guard holdActive else { return }
        holdOffset = min(0, translation)
        guard translation <= -Self.slideToCancelDistance else { return }
        holdActive = false
        holdOffset = 0
        recorder.cancel()
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        showVoiceHint("Recording cancelled")
    }

    /// Finger lifted normally: send (unless the slide already cancelled it).
    private func holdEnded() {
        guard holdActive else { return }
        holdActive = false
        holdOffset = 0
        sendRecording()
    }

    /// The system cancelled the press (call, app switch, Control Center…). Keep what was
    /// recorded, paused, so the person can still Send or Cancel it.
    private func holdInterrupted() {
        guard holdActive else { return }
        holdActive = false
        holdOffset = 0
        recorder.pause(reason: "Recording paused")
    }

    private func sendRecording() {
        holdActive = false
        guard let uid = appSession.auth.userId else {
            recorder.cancel()
            return
        }
        guard let recording = recorder.finish() else {
            showVoiceHint(liveMode
                          ? voiceHoldHint
                          : "Too short to send.")
            return
        }
        errorMessage = nil
        mediaOutbox.sendVoice(recording, chatId: chatId, senderId: uid, replyToId: takeReplyTarget())
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Throws away a voice or video message that is being recorded.
    private func cancelRecording() {
        holdActive = false
        recorder.cancel()
        videoHoldActive = false
        videoRecorder.cancel()
    }

    private func showVoiceHint(_ text: String) {
        withAnimation { voiceHint = text }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if voiceHint == text { withAnimation { voiceHint = nil } }
        }
    }

    // MARK: Quick video messages

    private static let pickerHoldHint = "Hold the button, slide up to the mic or camera, release to send."

    private var voiceHoldHint: String {
        usesRecordPicker ? Self.pickerHoldHint : "Hold the mic to record, release to send."
    }

    private var videoHoldHint: String {
        usesRecordPicker ? Self.pickerHoldHint : "Hold the video button to record, release to send."
    }

    /// One button for voice and video messages. Without a camera there is only the mic.
    private var usesRecordPicker: Bool {
        recordLayout == .fourButtons && VideoMessageRecorder.isAvailable
    }

    /// A voice or video message is being recorded in the composer.
    private var isRecording: Bool { recorder.isActive || videoRecorder.isActive }

    private func startVideoMessage(isHold: Bool) {
        guard !recorder.isActive, videoRecorder.phase == .idle, appSession.auth.userId != nil else { return }
        voiceHint = nil
        errorMessage = nil
        videoHoldActive = isHold
        videoHoldOffset = 0
        // Before the microphone is on, which mutes haptics.
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        videoRecorder.start(onLimit: videoReachedLimit) { failure in
            videoHoldActive = false
            switch failure {
            case .interrupted: showVoiceHint("Recording cancelled")
            case .cameraFailed: errorMessage = "Couldn't record a video."
            }
        }
    }

    private func videoHoldChanged(_ translation: CGFloat) {
        guard videoHoldActive else { return }
        videoHoldOffset = min(0, translation)
        videoSlideOrLimitChanged()
    }

    /// The clip waits for Send or Cancel, also when the button is still held.
    private func videoReachedLimit() {
        if videoHoldActive { videoSlideOrLimitChanged() }
        AccessibilityNotification.Announcement("Recording stopped. Send or cancel it.").post()
    }

    /// The held button moved, or the clip has its full length.
    private func videoSlideOrLimitChanged() {
        switch VideoMessageHold.action(
            offset: videoHoldOffset,
            cancelDistance: Self.slideToCancelDistance,
            reachedLimit: videoRecorder.reachedLimit
        ) {
        case .keepRecording:
            break
        case .cancel:
            cancelRecording()
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showVoiceHint("Recording cancelled")
        case .askToSend:
            // Lifting the finger does nothing from here on.
            videoHoldActive = false
            videoHoldOffset = 0
        }
    }

    /// Finger lifted normally: send (unless the slide or the time limit already ended it).
    private func videoHoldEnded() {
        guard videoHoldActive else { return }
        sendVideoMessage()
    }

    /// The system cancelled the press (call, app switch, Control Center…).
    private func videoHoldInterrupted() {
        guard videoHoldActive else { return }
        cancelRecording()
        showVoiceHint("Recording cancelled")
    }

    private func sendVideoMessage() {
        let wasHold = videoHoldActive
        videoHoldActive = false
        guard let uid = appSession.auth.userId else {
            videoRecorder.cancel()
            return
        }
        guard videoRecorder.elapsed >= VideoMessageLimits.minDuration else {
            videoRecorder.cancel()
            showVoiceHint(wasHold ? videoHoldHint : "Too short to send.")
            return
        }
        let replyToId = takeReplyTarget()
        Task {
            guard let clip = await videoRecorder.finish() else {
                restoreReplyTarget(replyToId)
                errorMessage = "Couldn't record a video."
                return
            }
            mediaOutbox.sendCapture(.quickVideo(clip), chatId: chatId, senderId: uid, replyToId: replyToId)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    /// Keeps the player's open thread current, stops and forgets deleted voice messages, and
    /// auto-plays a newly arrived one when Live Mode is on.
    private func voiceMessagesChanged(old: [Message], new: [Message]) {
        let uid = appSession.auth.userId ?? ""
        let player = VoicePlayer.shared
        player.setThread(chatId: chatId, currentUid: uid)

        let wasDeleted = Set(old.lazy.filter(\.isDeleted).map(\.id))
        let newlyDeleted = Set(new.lazy.filter { $0.isDeleted && $0.type == .audio && !wasDeleted.contains($0.id) }.map(\.id))
        if !newlyDeleted.isEmpty {
            player.stop(ifCurrentIn: newlyDeleted)
            for id in newlyDeleted { VoiceAudioCache.remove(chatId: chatId, messageId: id) }
        }

        guard liveMode,
              scenePhase == .active,
              !isRecording,
              viewerTarget == nil,
              !showCamera,
              player.currentId == nil,
              let arrival = VoiceQueue.newArrivals(
                old: old,
                new: new,
                openedAt: openedAt,
                currentUid: uid,
                playedIds: player.playedIds
              ).first else { return }
        player.play(arrival)
    }

    /// Into the message box, to add text or take one out before sending.
    private func stagePicked(_ items: [PhotosPickerItem]) {
        guard appSession.auth.userId != nil else { return }
        errorMessage = nil
        mediaOutbox.stage(items, chatId: chatId)
    }

    /// Photos pasted into the message box go out right away.
    private func sendPasted(_ photos: [Data?]) {
        guard let uid = appSession.auth.userId else { return }
        errorMessage = photos.contains(nil) ? MediaError.unreadable.localizedDescription : nil
        for photo in photos.compactMap({ $0 }) {
            mediaOutbox.sendPasted(photo, chatId: chatId, senderId: uid, replyToId: takeReplyTarget())
        }
    }

    private func sendGif(_ gif: GifAttachment) {
        guard let uid = appSession.auth.userId else { return }
        errorMessage = nil
        let replyToId = takeReplyTarget()
        Task {
            do {
                try await mediaOutbox.confirmingDelivery(chatId: chatId) { id in
                    try await repository.sendGif(gif, chatId: chatId, senderId: uid, replyToId: replyToId, messageId: id)
                }
            } catch {
                restoreReplyTarget(replyToId)
                errorMessage = ChatAccess.sendErrorText(error, what: "that GIF")
            }
        }
    }

    private func sendPoll(_ poll: Poll) {
        guard let uid = appSession.auth.userId else { return }
        pollDraft = PollDraft()
        errorMessage = nil
        let replyToId = takeReplyTarget()
        Task {
            do {
                try await mediaOutbox.confirmingDelivery(chatId: chatId) { id in
                    try await repository.sendPoll(poll, chatId: chatId, senderId: uid, replyToId: replyToId, messageId: id)
                }
            } catch {
                // Back in the composer the next time it opens.
                pollDraft = PollDraft(poll)
                restoreReplyTarget(replyToId)
                errorMessage = ChatAccess.sendErrorText(error, what: "that poll")
            }
        }
    }

    private func vote(for option: Int, in message: Message) {
        guard let uid = appSession.auth.userId,
              // As it is now, not as it was when the row was drawn.
              let live = messages.first(where: { $0.id == message.id }), live.isPoll else { return }
        let next = PollMessage.vote(afterTapping: option, current: live.pollVotes[uid])
        errorMessage = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            do {
                try await repository.setPollVote(chatId: chatId, messageId: message.id, uid: uid, option: next)
            } catch {
                errorMessage = ChatAccess.sendErrorText(error, what: "your vote")
            }
        }
    }

    // MARK: Games

    private var gameFeed: GameFeed {
        GameFeed(
            uid: appSession.auth.userId ?? "",
            listenToGame: { [gameRepository, chatId] in
                gameRepository.listenToGame(chatId: chatId, gameId: $0, onChange: $1)
            },
            listenToResults: { [gameRepository, chatId] in
                gameRepository.listenToResults(chatId: chatId, gameId: $0, onChange: $1)
            },
            // Players who left the group aren't in memberIds.
            onPeople: { [appSession] uids in Task { await appSession.prefetchProfiles(uids: uids) } }
        )
    }

    /// For the circle of players in Word Bomb.
    private func gameAvatar(for uid: String) -> MessageSenderAvatar {
        let profile = appSession.profile(for: uid)
        return MessageSenderAvatar(
            name: TriviaText.shownName(displayName(for: uid)),
            colorHex: profile?.avatarColor ?? AvatarPalette.colors[0],
            photoURL: profile?.photoURL
        )
    }

    private func gameCardAppeared(_ message: Message) {
        if let gameId = message.gameId { gameFollower.cardAppeared(gameId, feed: gameFeed) }
    }

    private func startGame(mode: GameMode) {
        guard !isStartingGame, appSession.auth.userId != nil else { return }
        isStartingGame = true
        errorMessage = nil
        Task {
            defer { isStartingGame = false }
            do {
                let started = try await gameRepository.start(chatId: chatId, mode: mode)
                // The card is in the thread for whoever is busy with something else by now.
                guard ActiveChatTracker.shared.viewingChatId == chatId, !accessLost, !isAnythingOpen, !isRecording else { return }
                openGame = OpenGame(gameId: started.gameId, mode: mode, today: started.today)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// A sheet, menu, alert or full-screen view is up, so no other one can open.
    private var isAnythingOpen: Bool {
        editDraft != nil || advancedDraft != nil || selectTextTarget != nil || reactionTarget != nil
            || emojiReactionTarget != nil || reportTarget != nil || deleteTarget != nil || viewerTarget != nil
            || showInfo || showPollComposer || pollVotesTargetId != nil || openGame != nil
            || showPins || openList != nil || effectPickerDraft != nil || inspector != nil
            || showPaywall || showMicDenied || isAttaching
    }

    private func sendCaptured(_ capture: CameraCapture) {
        guard let uid = appSession.auth.userId else {
            capture.removeFile()
            return
        }
        errorMessage = nil
        mediaOutbox.sendCapture(capture, chatId: chatId, senderId: uid, replyToId: takeReplyTarget())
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
            name: senderName(for: message),
            colorHex: profile?.avatarColor ?? AvatarPalette.colors[0],
            photoURL: profile?.photoURL
        )
    }

    private func senderName(for message: Message) -> String {
        displayName(for: message.senderId) ?? "Family"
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
        guard let uid = appSession.auth.userId else { return }
        chatListener = repository.listenToChat(chatId: chatId, uid: uid) { access in
            switch access {
            case .available(let chat):
                accessLost = false
                self.chat = chat
                if !hasNotedUnread {
                    noteUnread()
                    markRead()
                }
                Task { await appSession.prefetchProfiles(for: [chat]) }
            case .lost:
                // Signing out also ends access; that isn't leaving the chat.
                guard appSession.auth.userId == uid else { return }
                accessLost = true
                // The chat list closes this thread and says why.
                if !isLeaving {
                    appSession.chatAccessLost(
                        chatId: chatId, title: currentChat.map { appSession.title(for: $0) }
                    )
                }
            case .unknown:
                break
            }
        }
        typingListener = repository.listenToTyping(chatId: chatId, excluding: uid) { typingAt in
            guard typingAt != self.typingAt else { return }
            self.typingAt = typingAt
            // So typing that is already over isn't shown until the next tick.
            updateTypingNow(Date())
        }
        pinsListener = repository.listenToPins(chatId: chatId) { pins in
            if pins != self.pins { self.pins = pins }
            watchOriginalsNotLoaded()
            Task { await appSession.prefetchProfiles(uids: Set(pins.map(\.pinnedBy))) }
        }
        // Always empty in 1:1 chats, which have no link.
        joinRequestsListener = repository.listenToJoinRequests(chatId: chatId) { uids in
            if uids != joinRequests { joinRequests = uids }
            Task { await appSession.prefetchProfiles(uids: Set(uids)) }
        }
        let pager = messagePager ?? MessagePager { [repository, chatId] range, onChange in
            let listener = repository.listenToMessages(chatId: chatId, range: range, onChange: onChange)
            return { listener.remove() }
        }
        messagePager = pager
        let tracker = autoScroll
        pager.start(canInsertOlder: { !tracker.state.isUserManipulating && !tracker.state.jumpInFlight }) { loaded, hasOlder in
            let messages = TapbackLogic.keepingSent(mediaOutbox.confirmingDelivered(loaded), shown: self.messages)
            if hasOlder != hasOlderMessages { hasOlderMessages = hasOlder }
            if TapbackLogic.onlyAddsReactions(old: self.messages, new: messages) {
                tracker.reactionsAdded(now: Date())
                withAnimation(TapbackLogic.animation) { self.messages = messages }
            } else if messages != self.messages {
                self.messages = messages
            }
            updateUnreadJump(isConfirmed: pager.isConfirmed)
            // People who left the group or deleted their account aren't in memberIds.
            let senders = Set(messages.filter { !$0.isSystem }.map(\.senderId))
            Task { await appSession.prefetchProfiles(uids: senders) }
            watchOriginalsNotLoaded()
            dropTargetsDeletedRemotely(messages)
            mediaOutbox.reconcile(chatId: chatId, messageIds: messages.map(\.id))
            mediaOutbox.watchDelivery(chatId: chatId, messages: messages)
        }
        startSurprise()
    }

    private func startSurprise() {
        surpriseWatch.start(isTestBuild: PlusStore.shared.isTestBuild) { [repository, chatId] range, onChange in
            let listener = repository.listenToMessages(chatId: chatId, range: range, onChange: onChange)
            return { listener.remove() }
        }
    }

    /// Access was lost: nothing opened from this thread can be used or saved any more.
    private func closeEverythingOpen() {
        showInfo = false
        showPins = false
        showCamera = false
        showMicDenied = false
        reactionTarget = nil
        emojiReactionTarget = nil
        selectTextTarget = nil
        editDraft = nil
        deleteTarget = nil
        replyTargetId = nil
        advancedDraft = nil
        effectPickerDraft = nil
        showPollComposer = false
        pollVotesTargetId = nil
        openGame = nil
        openList = nil
        reportTarget = nil
        inspector = nil
        viewerTarget = nil
        errorMessage = nil
        cancelRecording()
        mediaOutbox.unstageAll(chatId: chatId)
    }

    private func handleDraftChange(_ value: String) {
        if var formatted = formattedDraft, formatted.text != value {
            formatted.sync(to: value)
            formattedDraft = formatted.isPlain ? nil : formatted
        }
        if value.isEmpty, !restoredReplyIds.isEmpty {
            // Sent or deleted. Until then they stay saved, in case the chat is closed.
            NotificationReplySender.shared.forget(ids: restoredReplyIds)
            restoredReplyIds = []
            if errorMessage == Self.failedReplyText { errorMessage = nil }
        }
        // Opening a chat that has a draft isn't typing.
        let isRestored = value == restoredText
        restoredText = nil
        if !isRestored { publishTyping(value) }
        saveDraft()
    }

    /// Puts back what was typed here before and not sent.
    private func restoreDraft() {
        guard !hasRestoredDraft, let uid = appSession.auth.userId else { return }
        hasRestoredDraft = true
        guard draft.isEmpty, let saved = MessageDraftStore().load(chatId: chatId, uid: uid) else { return }
        restoredText = saved.text
        composer.plainMentions.keys = saved.plainMentions ?? []
        keepDraft(saved.richText)
        draftEffect = saved.effect
        replyTargetId = saved.replyToId
        let failedIds = NotificationReplySender.shared.failedReplies(chatId: chatId, uid: uid).map(\.id)
        restoredReplyIds = saved.restoredReplyIds.intersection(failedIds)
        if !restoredReplyIds.isEmpty { errorMessage = Self.failedReplyText }
    }

    /// Keeps the unsent message for the next visit, also when the app is closed. Pass the text
    /// when it isn't in the message box.
    private func saveDraft(_ text: RichText? = nil) {
        guard hasRestoredDraft, let uid = appSession.auth.userId else { return }
        MessageDraftStore().save(
            MessageDraft(
                text ?? formattedDraft ?? RichText(draft),
                effect: draftEffect,
                replyToId: replyTargetId,
                restoredReplyIds: restoredReplyIds,
                plainMentions: composer.plainMentions.keys
            ),
            chatId: chatId, uid: uid
        )
    }

    /// Puts replies typed into a notification that couldn't be sent in the message box.
    private func restoreFailedReplies() {
        // The advanced composer replaces the message box's text when it closes.
        guard advancedDraft == nil, let uid = appSession.auth.userId else { return }
        let replies = NotificationReplySender.shared.failedReplies(chatId: chatId, uid: uid)
            .filter { !restoredReplyIds.contains($0.id) }
        guard !replies.isEmpty else { return }
        restoredReplyIds.formUnion(replies.map(\.id))
        let current = restoredText ?? composer.currentText() ?? draft
        draft = ([current].filter { !$0.isEmpty } + replies.map(\.text)).joined(separator: "\n")
        errorMessage = Self.failedReplyText
    }

    private func publishTyping(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            clearTyping()
            return
        }
        guard !accessLost, !hasLeft, let uid = appSession.auth.userId, typingPulse.typed() else { return }
        repository.setTyping(chatId: chatId, uid: uid, isTyping: true)
    }

    /// Writes nothing when this device hasn't said that the user is typing.
    private func clearTyping() {
        guard typingPulse.stopped(), !accessLost, !hasLeft, let uid = appSession.auth.userId else { return }
        repository.setTyping(chatId: chatId, uid: uid, isTyping: false)
    }

    /// Only while the app is on screen: a message arriving just after the phone is locked
    /// hasn't been read, and must stay in the badge and in Notification Center.
    /// Writes nothing when there is nothing to mark; see `ReadMarker`.
    private func markRead() {
        guard scenePhase == .active, hasNotedUnread, !accessLost, !hasLeft, let uid = appSession.auth.userId else { return }
        PushNotificationService.shared.clearNotifications(openedChatId: chatId)
        guard let currentChat,
              let mark = readMarker.next(chat: currentChat, messages: messages, currentUid: uid) else { return }
        Task {
            do {
                try await repository.markRead(chatId: chatId, uid: uid)
            } catch {
                readMarker.failed(mark)
            }
        }
    }

    /// A new message can show before the chat says there is one. And the time the chat was read is
    /// this phone's until the server's is known, which can be before a message that came meanwhile.
    /// Not for other changes: marking this chat unread in the list beside it has to stay.
    private func markReadIfNews(oldChat: Chat?, newChat: Chat?) {
        guard let uid = appSession.auth.userId,
              oldChat?.lastMessageAt != newChat?.lastMessageAt
                || oldChat?.lastReadAt[uid] != newChat?.lastReadAt[uid] else { return }
        markRead()
    }

    /// A message deleted (by its sender, maybe on another device) while its reaction picker,
    /// text selection, edit or poll votes sheet, delete confirmation, or full-screen viewer is open, or while
    /// a reply to it is being written: close them. An open game isn't among them: its screen
    /// says that the game was deleted and closes itself.
    private func dropTargetsDeletedRemotely(_ messages: [Message]) {
        let deletedIds = Set(messages.filter(\.isDeleted).map(\.id))
        guard !deletedIds.isEmpty else { return }
        if let target = reactionTarget, deletedIds.contains(target.id) { reactionTarget = nil }
        if let target = emojiReactionTarget, deletedIds.contains(target.id) { emojiReactionTarget = nil }
        if let target = selectTextTarget, deletedIds.contains(target.id) { selectTextTarget = nil }
        if let target = editDraft, deletedIds.contains(target.id) { editDraft = nil }
        if let target = deleteTarget, deletedIds.contains(target.id) { deleteTarget = nil }
        if let pollVotesTargetId, deletedIds.contains(pollVotesTargetId) { self.pollVotesTargetId = nil }
        if let replyTargetId, deletedIds.contains(replyTargetId) { self.replyTargetId = nil }
        if let viewerTarget {
            let livePaths = Set(messages.filter { !$0.isDeleted }.compactMap(\.mediaPath))
            let path: String
            switch viewerTarget {
            case .image(let imagePath, _): path = imagePath
            case .video(let videoPath): path = videoPath
            }
            if !livePaths.contains(path) { self.viewerTarget = nil }
        }
    }

    private func saveEdit(of message: Message, newText: RichText, effect: MessageEffect?) {
        guard let uid = appSession.auth.userId else { return }
        let preview = MessageEditing.chatPreviewAfterEditing(message, newText: newText.text, messages: messages)
        errorMessage = nil
        Task {
            do {
                try await repository.editText(message, uid: uid, newText: newText, effect: effect, chatPreview: preview)
            } catch {
                let failure = "Couldn't save your edit. \(error.localizedDescription)"
                // Reopen with what was typed, unless the message is gone or something else is open.
                if let current = messages.first(where: { $0.id == message.id }),
                   MessageEditing.canEdit(current, currentUid: uid), !isAnythingOpen {
                    editDraft = MessageEditDraft(message: current, text: newText, effect: effect, errorText: failure)
                } else {
                    errorMessage = failure
                }
            }
        }
    }

    private func deleteForEveryone(_ message: Message) {
        guard let uid = appSession.auth.userId,
              MessageDeletion.canDelete(message, currentUid: uid) else { return }
        let preview = MessageDeletion.chatPreviewAfterDeleting(
            message,
            messages: messages,
            deleterName: knownNames[uid]
        )
        errorMessage = nil
        Task {
            do {
                try await repository.deleteForEveryone(message, uid: uid, chatPreview: preview)
            } catch {
                errorMessage = "Couldn't delete that message. \(error.localizedDescription)"
            }
        }
    }

    private func applyReaction(_ tapped: Tapback, to message: Message) {
        guard let uid = appSession.auth.userId else { return }
        // As it is now, not as it was when the menu opened.
        let live = messages.first { $0.id == message.id } ?? message
        let next = TapbackLogic.toggled(live.tapbacks[uid], tapped: tapped)
        Task {
            try? await repository.setReaction(chatId: chatId, messageId: message.id, uid: uid, tapback: next)
        }
        if let next { appSession.countReaction(next) }
    }

    /// Holding Send opens the effect picker, and lifting the finger after that is not a tap.
    private func sendTapped() {
        guard effectPickerDraft == nil else { return }
        if recorder.isActive {
            sendRecording()
        } else if videoRecorder.isActive {
            sendVideoMessage()
        } else {
            send()
        }
    }

    /// Send was held down.
    private func openEffectPicker() {
        guard !isRecording, appSession.auth.userId != nil, effectPickerDraft == nil else { return }
        let text = currentDraft()
        guard !text.isBlank else { return }
        effectPickerDraft = AdvancedDraft(text: text, effect: draftEffect)
    }

    private func sendWithEffect(_ effect: MessageEffect?) {
        effectPickerDraft = nil
        effects.hold()
        draftEffect = effect
        send()
    }

    /// What is in the message box, with its formatting. Ends dictation.
    private func currentDraft() -> RichText {
        // Before reading the text: ending dictation can still add its last words.
        _ = KeyboardDictation.endIfActive()
        var text = formattedDraft ?? RichText()
        text.sync(to: composer.currentText() ?? draft)
        return text
    }

    private func send() {
        guard let uid = appSession.auth.userId else { return }
        // Taking the text forgets these.
        let plainMentions = composer.plainMentions.keys
        // Ending dictation can still add its last words, so the box itself has the final text.
        let text = composer.takeText() ?? draft
        var message = formattedDraft ?? RichText()
        message.sync(to: text)
        if message.isBlank {
            // Photos without text. An effect that was picked stays for the text to come.
            formattedDraft = nil
            draft = ""
            sendStaged(text: nil, uid: uid)
            return
        }
        let effect = draftEffect
        formattedDraft = nil
        draftEffect = nil
        draft = ""
        sendText(message, effect: effect, plainMentions: plainMentions, uid: uid)
    }

    /// Opens the advanced composer with what is in the message box, or the paywall.
    private func openAdvancedComposer() {
        guard PlusStore.shared.hasPlus else {
            showPaywall = true
            return
        }
        advancedDraft = AdvancedDraft(text: currentDraft(), effect: draftEffect)
    }

    private func advancedDraftChanged(_ text: RichText, effect: MessageEffect?) {
        draftEffect = effect
        publishTyping(text.text)
        saveDraft(text)
    }

    /// The advanced composer was closed without sending.
    private func advancedComposerClosed(_ text: RichText, effect: MessageEffect?) {
        draftEffect = effect
        keepDraft(text)
        saveDraft(text)
    }

    /// Puts an unsent message in the message box.
    private func keepDraft(_ text: RichText) {
        formattedDraft = text.isPlain ? nil : text
        draft = text.text
    }

    private func sendAdvanced(_ message: RichText, effect: MessageEffect?) {
        guard let uid = appSession.auth.userId else {
            keepDraft(message)
            draftEffect = effect
            return
        }
        effects.hold()
        let plainMentions = composer.plainMentions.keys
        _ = composer.takeText()
        composer.plainMentions.keys = []
        formattedDraft = nil
        draftEffect = nil
        draft = ""
        // The message box may have been empty all along, so its text doesn't change.
        saveDraft(RichText())
        sendText(message, effect: effect, plainMentions: plainMentions, uid: uid)
    }

    /// Sends the photos and videos in the message box, if any, and `text` after them.
    private func sendStaged(text: PendingText?, uid: String) {
        guard !mediaOutbox.staged(in: chatId).isEmpty else { return }
        errorMessage = nil
        mediaOutbox.sendStaged(chatId: chatId, senderId: uid, text: text, replyToId: takeReplyTarget())
    }

    private func sendText(_ message: RichText, effect: MessageEffect?, plainMentions: Set<String>, uid: String) {
        guard !message.isBlank else { return }
        clearTyping()
        let mentions = MessageMentions.mentioned(in: message.trimmed().text, people: mentionCandidates, plain: plainMentions)
        if !mediaOutbox.staged(in: chatId).isEmpty {
            // If it can't be sent, it stays in the thread with Retry, like the photos.
            sendStaged(text: PendingText(text: message, effect: effect, mentions: mentions), uid: uid)
            return
        }
        let replyToId = takeReplyTarget()
        let auth = appSession.auth
        Task {
            do {
                try await mediaOutbox.confirmingDelivery(chatId: chatId) { id in
                    try await repository.sendText(
                        chatId: chatId, senderId: uid, text: message, effect: effect, replyToId: replyToId,
                        mentions: mentions, messageId: id
                    )
                }
            } catch {
                // For when this chat was left in the meantime. Never over something typed since.
                let store = MessageDraftStore()
                if auth.userId == uid, store.load(chatId: chatId, uid: uid) == nil {
                    store.save(
                        MessageDraft(message, effect: effect, replyToId: replyToId, plainMentions: plainMentions),
                        chatId: chatId, uid: uid
                    )
                }
                composer.plainMentions.keys = plainMentions
                keepDraft(message)
                draftEffect = effect
                restoreReplyTarget(replyToId)
                errorMessage = ChatAccess.sendErrorText(error, what: "that message")
            }
        }
    }
}

/// What the advanced composer and the effect picker open with.
private struct AdvancedDraft: Identifiable {
    let id = UUID()
    let text: RichText
    let effect: MessageEffect?
}

/// Mutable scroll bookkeeping for `ChatThreadView`. Not observable on purpose:
/// it changes every scroll frame and must not trigger view updates.
final class ChatAutoScrollTracker {
    var state = ChatAutoScroll()
    /// Messages pushed up past the newest one, to look at the background.
    let lift = ThreadLift()
    var topInset: CGFloat = 0
    var jumpButtonRoom: CGFloat = 0
    var segments = ThreadSegments()
    var contentFrame: CGRect = .zero
    var viewportHeight: CGFloat = 0
    /// Laid-out rows only: true when part of the row is hidden below the visible area.
    var rowBelowFold: [String: Bool] = [:]
    var rowHeights: [String: CGFloat] = [:]
    /// Laid-out messages, relative to the top of the visible area.
    var rowFrames: [String: CGRect] = [:]
    /// The last frame of every message, also of those that aren't laid out any more.
    private var lastFrames: [String: CGRect] = [:]
    /// How many copies of a row are laid out. While the list lays rows out again, the new one
    /// can appear before the old one disappears.
    private var shownRows: [String: Int] = [:]

    func rowMoved(_ id: String, to frame: CGRect) {
        lastFrames[id] = frame
        if shownRows[id] != nil { rowFrames[id] = frame }
    }

    /// A row that comes back in the same place it left from doesn't report its frame or height again.
    func rowAppeared(_ id: String) {
        shownRows[id, default: 0] += 1
        rowFrames[id] = lastFrames[id]
        if rowHeights[id] == nil, let frame = lastFrames[id] {
            rowHeights[id] = (frame.height * 2).rounded() / 2
            rowBelowFold[id] = frame.maxY > viewportHeight + 1
        }
    }

    /// - Returns: False when another copy of the row is still there.
    @discardableResult
    func forgetRow(_ id: String) -> Bool {
        if let count = shownRows[id], count > 1 {
            shownRows[id] = count - 1
            return false
        }
        shownRows[id] = nil
        rowBelowFold[id] = nil
        rowHeights[id] = nil
        rowFrames[id] = nil
        return true
    }

    /// Call when the list rests at the bottom.
    func dropStaleFrames(orderedIds: [String]) {
        let frames = ChatAutoScroll.framesUpFromBottom(orderedIds: orderedIds, rowFrames: rowFrames)
        // Empty when the last message is further up, above media that is still being sent.
        if !frames.isEmpty { rowFrames = frames }
    }

    /// Call when rows were added above, before `rowFrames` has their new positions.
    func keepPlace(_ proxy: ScrollViewProxy) {
        guard let place = ChatAutoScroll.placeToKeep(rowFrames: rowFrames, viewportHeight: viewportHeight),
              let minY = rowFrames[place.id]?.minY else { return }
        let segment = segmentPlace(of: place.id)
        let scroll = {
            // With new rows above it, the message may not be laid out yet; then only its
            // segment can be scrolled to.
            if let segment { proxy.scrollTo(segment.id, anchor: segment.anchor) }
            proxy.scrollTo(place.id, anchor: place.anchor)
        }
        scroll()
        // The list only estimates the heights of rows it hasn't laid out, so this can land a
        // little off. The next frames know better.
        correctPlaceTask?.cancel()
        correctPlaceTask = Task { @MainActor [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled, let self, !self.state.isUserManipulating, !self.scrollScheduled else { return }
                if let now = self.rowFrames[place.id]?.minY, abs(now - minY) <= 1 { continue }
                scroll()
            }
        }
    }

    /// The segment a laid-out message is in, and the scroll anchor that keeps it where it is.
    private func segmentPlace(of messageId: String) -> (id: Int, anchor: UnitPoint)? {
        guard let id = segments.segmentId(of: messageId) else { return nil }
        let frame = rowFrames.filter { segments.segmentId(of: $0.key) == id }.values.reduce(CGRect.null) { $0.union($1) }
        guard !frame.isNull else { return nil }
        let room = viewportHeight - frame.height
        return (id, UnitPoint(x: 0.5, y: abs(room) < 0.5 ? 0 : frame.minY / room))
    }

    private var correctPlaceTask: Task<Void, Never>?

    var lastContentHeight: CGFloat?
    /// The row to hold on to while the list rests, and where it is.
    private var restingPlace: (id: String, minY: CGFloat)?
    private var restTask: Task<Void, Never>?

    /// Call whenever the content moved or changed size. The lazy stack can change its mind about
    /// the height of rows out of sight above a very long message while the list is at rest, which
    /// moves everything below them. This puts the message back.
    func contentMoved(heightChanged: Bool, proxy: ScrollViewProxy) {
        if heightChanged, let place = restingPlace, !state.isUserManipulating, !state.isAtBottom, !state.jumpInFlight {
            // The rows' new frames arrive in the same update as the content's.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.state.isUserManipulating, !self.state.jumpInFlight,
                      let frame = self.rowFrames[place.id], abs(frame.minY - place.minY) > 1 else { return }
                let room = self.viewportHeight - frame.height
                guard abs(room) > 1 else { return }
                proxy.scrollTo(place.id, anchor: UnitPoint(x: 0.5, y: place.minY / room))
            }
        }
        restingPlace = nil
        restTask?.cancel()
        restTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, let self, !self.state.isUserManipulating, !self.state.isAtBottom,
                  !self.state.jumpInFlight else { return }
            // Only with a row taller than the screen is everything above it out of sight.
            self.restingPlace = self.rowFrames
                .first { $0.value.height > self.viewportHeight && $0.value.minY < self.viewportHeight && $0.value.maxY > 0 }
                .map { ($0.key, $0.value.minY) }
        }
    }

    func forgetRestingPlace() {
        restTask?.cancel()
        restingPlace = nil
    }
    var scrollScheduled = false

    private var reactionsAddedAt: Date?

    /// Call right before reactions are added to messages, animated.
    func reactionsAdded(now: Date) {
        reactionsAddedAt = now
    }

    /// For a scroll to the bottom. One that makes room for a new reaction moves along with it.
    /// None while the thread opens: the newest messages are simply there.
    func scrollAnimation(now: Date) -> Animation? {
        if let openedAt, now.timeIntervalSince(openedAt) < ChatAutoScroll.settleTime { return nil }
        if let reactionsAddedAt, now.timeIntervalSince(reactionsAddedAt) < TapbackLogic.animationDuration {
            return TapbackLogic.animation
        }
        return .easeOut(duration: 0.2)
    }

    /// Pending "20 s after the last touch" scroll, if any.
    var delayedScrollTask: Task<Void, Never>?
    var delayedScrollDeadline: Date?

    private var finishScrollTask: Task<Void, Never>?

    /// Rows that are measured during the scroll to the bottom can leave it short of the bottom,
    /// far short when a very long message was just added. Scrolls the rest of the way, unless
    /// the user or a jump has moved the list since.
    func finishScrollToBottom(_ scroll: @escaping () -> Void) {
        finishScrollTask?.cancel()
        finishScrollTask = Task { @MainActor [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self, self.state.isAtBottom, !self.state.isUserManipulating,
                      !self.state.isMenuOpen, !self.state.jumpInFlight else { return }
                if self.state.distanceFromBottom > 1 { scroll() }
            }
        }
    }

    private var settledTask: Task<Void, Never>?
    private var hasMoved = false

    /// Runs `action` once the list has been still for a moment and `isReady`, or has been still
    /// for 3 seconds without that. Call on every move; only the first call's action is kept
    /// until it has run.
    func whenSettled(isReady: @escaping () -> Bool, _ action: @escaping (_ isReady: Bool) -> Void) {
        hasMoved = true
        guard settledTask == nil else { return }
        settledTask = Task { @MainActor [weak self] in
            // Counts looks at the list, not time: laying out many new rows can take longer than
            // the wait, and they haven't moved the list until that is done.
            var stillCount = 0
            var ready = false
            while !ready, stillCount < 30 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self else { return }
                stillCount = self.hasMoved ? 0 : stillCount + 1
                self.hasMoved = false
                ready = stillCount >= 3 && isReady()
            }
            self?.settledTask = nil
            action(ready)
        }
    }

    private var openedAt: Date?

    /// Call when the first messages are shown.
    func opened(now: Date) {
        openedAt = now
    }

    private var restingTask: Task<Void, Never>?

    /// Runs `check` once the list has been still for a moment, and again while it returns true,
    /// at most 3 times. Call on every move.
    func whenResting(_ check: @escaping () -> Bool) {
        restingTask?.cancel()
        restingTask = Task { @MainActor in
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, check() else { return }
            }
        }
    }

    func cancelRestingCheck() {
        restingTask?.cancel()
        restingTask = nil
    }

    /// The list rests at the bottom, but this row, its last one, isn't laid out.
    func isMissingAtBottom(_ rowId: String) -> Bool {
        viewportHeight > 0 && state.isRestingAtBottom && !lift.isLifted && !scrollScheduled && rowHeights[rowId] == nil
    }

    func cancelFinishScroll() {
        finishScrollTask?.cancel()
        finishScrollTask = nil
    }

    func cancelSettledCheck() {
        settledTask?.cancel()
        settledTask = nil
    }

    func cancelDelayedScroll() {
        delayedScrollTask?.cancel()
        delayedScrollTask = nil
        delayedScrollDeadline = nil
    }
}

private struct ThreadViewport: Equatable {
    var height: CGFloat
    /// Covered by the navigation bar.
    var topInset: CGFloat
}

struct ChatRowFold: Equatable {
    var belowFold: Bool
    var height: CGFloat
}

/// Reports whether a row is partly below the visible area of the scroll view, and its height.
/// Only fires when one of those changes, not on every scroll frame.
private struct ChatRowFoldTracking: ViewModifier {
    let onChange: (ChatRowFold) -> Void
    let onDisappear: () -> Void

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: ChatRowFold.self) { geometry in
                let height = (geometry.size.height * 2).rounded() / 2
                guard let visible = geometry.bounds(of: .scrollView) else {
                    return ChatRowFold(belowFold: true, height: height)
                }
                return ChatRowFold(belowFold: geometry.size.height > visible.maxY + 1, height: height)
            } action: { fold in
                onChange(fold)
            }
            .onDisappear(perform: onDisappear)
    }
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
    /// A finger starts to scroll, maybe while the list still moves from the last time.
    let onDragBegan: () -> Void

    @GestureState private var isTouching = false
    @State private var releaseTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                if phase == .interacting { onDragBegan() }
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
                        onDragBegan()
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

/// The icon's orange with a dark arrow; gray while there is nothing to send.
private struct SendIcon: View {
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: "arrow.up.circle.fill")
            .font(.system(size: 30))
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                isEnabled ? Color.onAccentFill : .appBackground,
                isEnabled ? Color.accentFill : Color(.systemGray2)
            )
    }
}

/// The thread's game sheet, which keeps its game up to date while it is open.
private struct GameSheetPresenter: ViewModifier {
    @Binding var openGame: OpenGame?
    let chatId: String
    let feed: GameFeed
    let follower: GameFollower
    let repository: ChatRepository
    let gameRepository: GameRepository
    let name: (String) -> String?
    let avatar: (String) -> MessageSenderAvatar
    @State var rematches = Rematches()

    /// The open game while it is one of these, so each kind of presentation has its own.
    private func opened(_ includes: @escaping (GameMode) -> Bool) -> Binding<OpenGame?> {
        Binding(
            get: { openGame.flatMap { includes($0.mode) ? $0 : nil } },
            set: { openGame = $0 }
        )
    }

    private func cardListener(_ messageId: String) -> (@escaping (Message?) -> Void) -> () -> Void {
        { [repository, chatId] onChange in
            let listener = repository.listenToMessage(chatId: chatId, messageId: messageId, onChange: onChange)
            return { listener.remove() }
        }
    }

    /// Opens the next game in place of the last, unless that was closed meanwhile.
    private func playAgain(_ open: OpenGame) -> PlayAgain? {
        rematches.button(chatId: chatId, gameId: open.gameId, mode: open.mode, server: gameRepository) { started in
            guard let current = openGame, current.gameId == open.gameId else { return }
            openGame = current.rematch(started)
            AccessibilityNotification.ScreenChanged().post()
        }
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: opened { !$0.coversScreen }) { open in
                let listenToCard = cardListener(open.gameId)
                Group {
                    switch open.mode {
                    case .trivia(let level):
                        GameSheet(
                            play: GamePlay(chatId: chatId, gameId: open.gameId, server: gameRepository),
                            level: level,
                            followed: follower.games[open.gameId],
                            uid: feed.uid,
                            name: name,
                            listenToCard: listenToCard
                        )
                    case .wordGuess:
                        WordGuessSheet(
                            play: WordGuessPlay(chatId: chatId, gameId: open.gameId, server: gameRepository, today: open.today),
                            followed: follower.games[open.gameId],
                            uid: feed.uid,
                            name: name,
                            listenToCard: listenToCard
                        )
                    case .links:
                        LinksSheet(
                            play: LinksPlay(chatId: chatId, gameId: open.gameId, server: gameRepository, today: open.today),
                            followed: follower.games[open.gameId],
                            uid: feed.uid,
                            name: name,
                            listenToCard: listenToCard
                        )
                    case .sudokuMini:
                        SudokuSheet(
                            play: SudokuPlay(
                                chatId: chatId, gameId: open.gameId, server: gameRepository,
                                saved: SudokuStore(uid: feed.uid, gameId: open.gameId), today: open.today
                            ),
                            followed: follower.games[open.gameId],
                            uid: feed.uid,
                            name: name,
                            listenToCard: listenToCard
                        )
                    case .gemBlitz, .wordHunt, .sprint2048, .wordBomb, .quickDraw:
                        EmptyView()
                    }
                }
                // A rematch starts from the beginning.
                .id(open.gameId)
                .environment(\.playAgain, playAgain(open))
            }
            .fullScreenCover(item: opened(\.coversScreen)) { open in
                Group {
                    switch open.mode {
                    case .wordHunt:
                        WordHuntCover(
                            play: .open(
                                chatId: chatId, gameId: open.gameId, server: gameRepository,
                                saved: HuntWordStore(uid: feed.uid, gameId: open.gameId), today: open.today
                            ),
                            followed: follower.games[open.gameId],
                            uid: feed.uid,
                            name: name,
                            listenToCard: cardListener(open.gameId)
                        )
                    case .sprint2048:
                        Sprint2048Cover(
                            play: .open(
                                chatId: chatId, gameId: open.gameId, server: gameRepository,
                                saved: GemMoveStore(key: GemMoveStore.sprintKey, uid: feed.uid, gameId: open.gameId),
                                today: open.today
                            ),
                            followed: follower.games[open.gameId],
                            uid: feed.uid,
                            name: name,
                            listenToCard: cardListener(open.gameId)
                        )
                    case .wordBomb:
                        WordBombCover(
                            play: WordBombPlay(chatId: chatId, gameId: open.gameId, uid: feed.uid, server: gameRepository),
                            followed: follower.games[open.gameId],
                            name: name,
                            avatar: avatar,
                            listenToCard: cardListener(open.gameId)
                        )
                    case .quickDraw:
                        QuickDrawCover(
                            play: QuickDrawPlay(chatId: chatId, gameId: open.gameId, uid: feed.uid, server: gameRepository),
                            voice: GameVoiceChat(chatId: chatId, gameId: open.gameId, uid: feed.uid, server: gameRepository),
                            followed: follower.games[open.gameId],
                            name: name,
                            avatar: avatar,
                            listenToCard: cardListener(open.gameId)
                        )
                    default:
                        GemBlitzCover(
                            play: GemBlitzPlay(
                                chatId: chatId, gameId: open.gameId, server: gameRepository,
                                saved: GemMoveStore(uid: feed.uid, gameId: open.gameId), today: open.today
                            ),
                            followed: follower.games[open.gameId],
                            uid: feed.uid,
                            name: name,
                            listenToCard: cardListener(open.gameId)
                        )
                    }
                }
                // A rematch starts from the beginning.
                .id(open.gameId)
                .environment(\.playAgain, playAgain(open))
            }
            .onChange(of: openGame) { _, open in
                follower.setOpen(open?.gameId, feed: feed)
            }
    }
}

struct MessageBubbleView: View {
    let message: Message
    let isOutgoing: Bool
    let senderName: String
    let showSenderName: Bool
    /// Decides which day a deleted message's time names; moves on at midnight.
    var now = Date()
    var senderAvatar: MessageSenderAvatar? = nil
    var statusText: String? = nil
    var currentUid: String = ""
    var names: [String: String] = [:]
    /// "Message deleted by …" for deleted messages.
    var tombstoneText: String? = nil
    /// Sender's profile color for text bubbles; nil or invalid keeps the default colors.
    var bubbleColorHex: String? = nil
    /// Font color the sender picked; nil is black or white by contrast.
    var bubbleTextColorHex: String? = nil
    /// The message this one replies to.
    var replyQuote: ReplyQuote? = nil
    var onOpenOriginal: () -> Void = {}
    /// Results to show when the message is a poll.
    var pollResults: PollResults? = nil
    var canVote = true
    var onVote: (Int) -> Void = { _ in }
    var onShowVotes: () -> Void = {}
    /// Set when the message is a game's card.
    var gameCard: GameCardInfo? = nil
    var onLongPress: () -> Void = {}
    var onInspect: (TapbackAggregate) -> Void = { _ in }
    var onOpenMedia: () -> Void = {}
    var effects: MessageEffectPlayer? = nil
    @Environment(\.threadSurface) private var surface

    /// Bubble colors: solid normally, see-through with an edge in the exact profile color
    /// over a background image.
    private struct Look {
        var fill: Color
        var solid: Color
        var text: Color
        var edge: Color? = nil
    }

    private var look: Look {
        if surface.isOverPhoto {
            guard let glass = ThreadGlass.bubble(hex: bubbleColorHex, textHex: bubbleTextColorHex) else {
                return Look(fill: ThreadGlass.panel(), solid: Color(.systemBackground), text: .primary)
            }
            return Look(fill: glass.fill, solid: glass.solid, text: glass.text, edge: bubbleColorHex.flatMap(Color.init(hex:)))
        }
        if let colors = ProfileBubbleColors(hex: bubbleColorHex, textHex: bubbleTextColorHex) {
            return Look(fill: colors.background, solid: colors.background, text: colors.foreground)
        }
        let fill = isOutgoing ? Color.accentFill : Color.appSurface
        return Look(fill: fill, solid: fill, text: isOutgoing ? .onAccentFill : .primary)
    }

    /// Photos and GIFs have no fill, so a frame carries the sender's color.
    private var mediaFrame: some View {
        bubbleEdge(bubbleColorHex.map {
            surface.isOverPhoto ? AvatarPalette.color(from: $0) : ProfileAccent.edgeOnThread($0)
        }, lineWidth: 3)
    }

    @ViewBuilder
    private func bubbleEdge(_ color: Color?, lineWidth: CGFloat) -> some View {
        if let color {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(color, lineWidth: lineWidth)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        let richText = MessageHelpers.richText(for: message)
        // A photo's or video's save button goes in the space beside it.
        let gutter: CGFloat = message.isMedia ? 0 : 48
        HStack(alignment: .bottom, spacing: 6) {
            if isOutgoing { Spacer(minLength: gutter) }
            if let senderAvatar, !isOutgoing {
                AvatarView(
                    name: senderAvatar.name,
                    colorHex: senderAvatar.colorHex,
                    photoURL: senderAvatar.photoURL,
                    size: 28
                )
                // Line the avatar up with the bubble rather than the small print below it.
                .padding(.bottom, message.isDeleted || message.isEdited ? 16 : 0)
            }
            VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 2) {
                if showSenderName {
                    Text(senderName)
                        .font(.caption2)
                        .foregroundStyle(surface.captionStyle)
                        .modifier(PhotoChip())
                        .padding(.horizontal, 4)
                }
                if let replyQuote {
                    ReplyQuoteView(quote: replyQuote, onTap: onOpenOriginal, onLongPress: onLongPress)
                }
                if message.isDeleted {
                    DeletedMessageBubble(
                        text: tombstoneText ?? MessageDeletion.deletedLabel,
                        timeText: MessageDeletion.tombstoneTimeText(for: message, now: now)
                    )
                } else if message.isMedia {
                    MediaBubbleContent(message: message, onOpen: onOpenMedia, onLongPress: onLongPress)
                        .overlay { mediaFrame }
                        .messageMenuTarget(id: message.id)
                        .saveButton(for: message, isOutgoing ? .before : .after)
                } else if message.isGif, let gif = message.gif {
                    GifBubbleContent(gif: gif, onLongPress: onLongPress)
                        .overlay { mediaFrame }
                        .messageMenuTarget(id: message.id)
                } else if let pollResults {
                    let look = look
                    PollBubbleContent(
                        results: pollResults,
                        canVote: canVote,
                        onVote: onVote,
                        onShowVotes: onShowVotes,
                        onLongPress: onLongPress
                    )
                    .foregroundStyle(look.text)
                    .messageMenuTarget(id: message.id)
                    .background(look.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay { bubbleEdge(look.edge, lineWidth: 1.5) }
                } else if let gameCard {
                    let look = look
                    GameCardContent(info: gameCard, onLongPress: onLongPress)
                        .foregroundStyle(look.text)
                        .messageMenuTarget(id: message.id)
                        .background(look.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay { bubbleEdge(look.edge, lineWidth: 1.5) }
                } else if message.isVoice {
                    let look = look
                    VoiceMessageBubble(
                        message: message,
                        currentUid: currentUid,
                        background: look.solid,
                        fill: surface.isOverPhoto ? look.fill : nil,
                        foreground: look.text,
                        onLongPress: onLongPress
                    )
                    .overlay { bubbleEdge(look.edge, lineWidth: 1.5) }
                    .messageMenuTarget(id: message.id)
                } else {
                    let look = look
                    // Big emoji stand on their own like a picture. Effects need the bubble, for
                    // their badge and Invisible Ink.
                    let hasBubble = message.effect != nil || BigEmoji.count(in: richText) == nil
                    FormattedMessageText(
                        richText: richText,
                        background: look.solid,
                        textColor: look.text,
                        mentionedNames: Array(message.mentions.values)
                    )
                        .invisibleInk(message, player: effects)
                        // The card would give away what Invisible Ink hides.
                        .linkPreview(for: effects?.isHidden(message) == true ? "" : richText.text)
                        .padding(.horizontal, hasBubble ? 12 : 4)
                        .padding(.vertical, hasBubble ? 8 : 0)
                        .foregroundStyle(look.text)
                        .messageMenuTarget(id: message.id)
                        .background(
                            hasBubble ? look.fill : .clear,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                        .overlay { bubbleEdge(hasBubble ? look.edge : nil, lineWidth: 1.5) }
                        // Without a bubble there is nothing around the emoji to touch.
                        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .onMessageLongPress(text: richText.text, perform: onLongPress)
                        .messageEffectTap(message, player: effects)
                        .messageEffectBadge(message, player: effects, makesRoom: true, onLongPress: onLongPress)
                        .messageEffect(message, player: effects, growth: 1.35, anchor: isOutgoing ? .trailing : .leading)
                }
                let aggregates = message.isDeleted
                    ? []
                    : TapbackLogic.aggregates(from: message.tapbacks, currentUid: currentUid)
                if !aggregates.isEmpty {
                    TapbackSummaryRow(aggregates: aggregates, onInspect: onInspect)
                }
                if !message.isDeleted, message.isEdited || statusText != nil {
                    HStack(spacing: 6) {
                        if message.isEdited {
                            Text(MessageEditing.editedLabel)
                                .font(.caption2)
                                .foregroundStyle(surface.captionStyle)
                        }
                        if let statusText {
                            Text(statusText)
                                .font(.caption2)
                                .foregroundStyle(surface.captionStyle)
                        }
                    }
                    .modifier(PhotoChip())
                }
            }
            // Centered text is as wide as it may be, and a save button needs to know if it fits:
            // they get the space before the spacer does.
            .layoutPriority(message.isMedia || (!message.isDeleted && richText.needsFullWidth) ? 1 : 0)
            if !isOutgoing { Spacer(minLength: gutter) }
        }
    }
}

struct MessageSenderAvatar: Equatable {
    var name: String
    var colorHex: String
    var photoURL: String?
}

/// Tombstone for a message deleted for everyone: no content, reactions, or status.
struct DeletedMessageBubble: View {
    let text: String
    let timeText: String
    @Environment(\.threadSurface) private var surface

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "trash")
                    .font(.caption)
                Text(text)
                    .italic()
            }
            .font(.subheadline)
            .foregroundStyle(surface.captionStyle)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                // Inside a panel it already has a backing.
                if surface == .photo { ThreadPanelBackground(cornerRadius: 18) }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(.separator), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            Text(timeText)
                .font(.caption2)
                .foregroundStyle(surface.captionStyle)
                .modifier(PhotoChip())
                .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .combine)
    }
}
