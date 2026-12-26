import Foundation
import Observation
import UIKit
import FirebaseFirestore

/// A message in one of the user's chats.
struct MessageLocation: Equatable {
    var chatId: String
    var messageId: String
}

/// A group's join link the person opened. Each opening counts, also of the same link.
struct OpenedJoinLink: Identifiable {
    let id = UUID()
    var code: String
}

@Observable
final class AppSession {
    let auth: AuthSession
    private let users = UserRepository()
    private let chats = ChatRepository()

    private(set) var profile: UserProfile?
    private(set) var profileLoaded = false
    /// Every chat, also those deleted from the list. See `listedChats`.
    private(set) var chatList: [Chat] = [] {
        didSet { updatePinnedUnread() }
    }
    /// Set when the chat list listener fails, so the list isn't mistaken for
    /// "no chats". Cleared when the listener delivers chats again.
    private(set) var chatListError: String?
    /// True once the chat list listener has delivered a snapshot this sign-in.
    private(set) var chatListLoaded = false
    /// Groups this person is invited to and hasn't answered yet.
    private(set) var groupInvites: [GroupInvite] = []
    private(set) var publicProfiles: [String: PublicProfile] = [:]
    var bannerError: String?
    /// Profile problems that should surface on the chat list, after profile setup
    /// or Settings is gone.
    var profileError: String?
    private(set) var isUpdatingPhoto = false
    var pendingChatId: String?
    /// Kept through sign-in and profile setup; the chat list shows it.
    var openedJoinLink: OpenedJoinLink?
    /// Kept through sign-in and profile setup; `RootView` handles it.
    var openedIMLink: OpenedIMLink?
    /// Search result being opened. Its chat takes it and scrolls there.
    var messageToOpen: MessageLocation?
    /// Per chat, what was read before a visit that ended before the missed messages were shown.
    /// See `UnreadJump.unfinishedReadAt`.
    @ObservationIgnored var unfinishedReadAt: [String: Date] = [:]
    private(set) var accountDeletion: AccountDeletion = .idle
    /// People the signed-in user blocked, oldest first.
    private(set) var blockedUids: [String] = []
    /// Messages the signed-in user bookmarked, newest bookmark first. Only they can see them.
    private(set) var bookmarks: [MessageBookmark] = []
    /// The chats in the grid above the chat list. See `pinnedChats`.
    private(set) var pins = PinnedChats() {
        didSet { updatePinnedUnread() }
    }
    /// For the badges in that grid.
    let pinnedUnread: PinnedUnreadCounts
    /// A chat the user can no longer read. The chat list closes it if it's open.
    var closedChat: ClosedChat?

    struct ClosedChat: Equatable {
        var chatId: String
        /// Shown on the chat list; nil when they left by themselves.
        var notice: String?
    }

    private let moderation = ModerationRepository()
    private var blocksListener: ListenerRegistration?
    private let bookmarkRepository = BookmarkRepository()
    private var bookmarksListener: ListenerRegistration?
    private let pinnedChatsRepository = PinnedChatsRepository()
    private var pinsListener: ListenerRegistration?
    /// The pins as last heard from Firestore, to go back to when a change can't be saved.
    @ObservationIgnored private var savedPins = PinnedChats()
    private var profileListener: ListenerRegistration?
    private var chatsListener: ListenerRegistration?
    private var invitesListener: ListenerRegistration?
    private var chatListenerUid: String?
    /// Bumped whenever the chat listener is (re)started or stopped, so callbacks
    /// from an older listener are ignored.
    private var chatListenerGeneration = 0
    private var chatListenerFailed = false
    /// A chat opened before the chats were loaded, such as from a notification.
    @ObservationIgnored private var openedBeforeLoading: String?
    /// The read times notifications were last cleared for.
    @ObservationIgnored private var clearedReadAt: [String: Date] = [:]
    private var chatRetryAttempt = 0
    private var chatRetryTask: Task<Void, Never>?
    private var chatRefreshWaiters: [CheckedContinuation<Void, Never>] = []
    private var chatRefreshTimeoutTask: Task<Void, Never>?
    private var publicProfileListeners: [String: ListenerRegistration] = [:]
    private var didRegisterForPush = false

    init(auth: AuthSession) {
        self.auth = auth
        pinnedUnread = PinnedUnreadCounts { [chats] chatId, start, onCount in
            guard let uid = auth.userId else { return {} }
            let listener = chats.listenToUnreadCount(
                chatId: chatId, after: start, uid: uid, limit: PinnedUnreadCounts.limit, onChange: onCount
            )
            return { listener.remove() }
        }
    }

    var needsProfileSetup: Bool {
        auth.isSignedIn && profileLoaded && profile == nil
    }

    func start() {
        PushNotificationService.shared.onOpenChat = { [weak self] chatId in
            self?.pendingChatId = chatId
        }
        refreshForAuthChange()
    }

    func refreshForAuthChange() {
        stopListeners()
        profile = nil
        profileLoaded = false
        chatList = []
        openedBeforeLoading = nil
        unfinishedReadAt = [:]
        groupInvites = []
        chatListError = nil
        chatListLoaded = false
        chatListenerUid = nil
        chatListenerFailed = false
        cancelChatRetry()
        chatRetryAttempt = 0
        publicProfiles = [:]
        bannerError = nil
        profileError = nil
        isUpdatingPhoto = false
        didRegisterForPush = false
        messageToOpen = nil
        accountDeletion = .idle
        blockedUids = []
        bookmarks = []
        savedPins = auth.userId.flatMap { PinnedChatsStore().load(uid: $0) } ?? PinnedChats()
        pins = savedPins
        closedChat = nil

        if auth.userId != nil { ChatKeys.shared.refresh(force: true) }
        let newUid = auth.userId
        Task { @MainActor in
            PlusStore.shared.setUser(newUid)
            AlertSoundLibrary.shared.setUser(newUid)
        }

        guard let uid = auth.userId else {
            profileLoaded = true
            Task { @MainActor in WatchBridge.shared.signedOut() }
            return
        }

        profileListener = users.listenToProfile(uid: uid, onChange: { [weak self] profile in
            guard let self else { return }
            let hadProfile = self.profile != nil
            self.profile = profile
            guard profile != nil else {
                // Loading, not profile setup, until it's known why the profile went away.
                if hadProfile { self.profileLoaded = false }
                self.resolveMissingProfile(uid: uid)
                return
            }
            self.profileLoaded = true
            self.updateWatch()
            self.startChatListener(uid: uid)
            // Register once per sign-in. Doing it on every profile snapshot
            // rewrote the push token (and updatedAt) each time the profile
            // document changed, which fed back into this listener.
            if !self.didRegisterForPush {
                self.didRegisterForPush = true
                PushNotificationService.shared.registerAfterSignIn()
            }
        }, onUnresolved: { [weak self] in
            guard let self else { return }
            // Listener error or undecodable existing profile: keep whatever profile
            // we already have, but stop showing the loading screen indefinitely.
            self.profileLoaded = true
        })
        Task { await NotificationReplySender.shared.reconcile(uid: uid) }
        blocksListener = moderation.listenToBlockedUids(uid: uid) { [weak self] uids in
            guard let self else { return }
            self.blockedUids = uids
            // Names for Settings > Blocked People, also without a shared chat.
            Task { await self.ensurePublicProfileListeners(for: Set(uids)) }
        }
        bookmarksListener = bookmarkRepository.listenToBookmarks(uid: uid) { [weak self] bookmarks in
            self?.bookmarks = bookmarks
        }
        pinsListener = pinnedChatsRepository.listen(uid: uid) { [weak self] pins in
            guard let self else { return }
            self.savedPins = pins
            if self.pins != pins { self.pins = pins }
            PinnedChatsStore().save(pins, uid: uid)
        }
    }

    func isBookmarked(_ messageId: String) -> Bool {
        bookmarks.contains { $0.id == messageId }
    }

    /// The bookmarks listener shows the result.
    func setBookmarked(_ bookmarked: Bool, messageId: String, chatId: String) async throws {
        guard let uid = auth.userId else { return }
        try await bookmarkRepository.setBookmarked(bookmarked, messageId: messageId, chatId: chatId, uid: uid)
    }

    /// Mark as Unread or Mark as Read in the chat list. The chat list listener shows the result.
    func setUnread(_ unread: Bool, chatId: String) async throws {
        guard let uid = auth.userId else { return }
        if unread {
            try await chats.markUnread(chatId: chatId, uid: uid)
        } else {
            try await chats.markRead(chatId: chatId, uid: uid)
        }
    }

    /// The chats to show in the chat list: without those the user deleted from it.
    var listedChats: [Chat] {
        let uid = auth.userId ?? ""
        return chatList.filter { !$0.isHidden(for: uid) }
    }

    /// The listed chats in the grid at the top, in its order.
    var pinnedChats: [Chat] { pins.pinned(in: listedChats) }

    /// The listed chats below the grid.
    var unpinnedChats: [Chat] { pins.unpinned(in: listedChats) }

    private func updatePinnedUnread() {
        guard let uid = auth.userId else { return pinnedUnread.stopAll() }
        pinnedUnread.update(pinned: pinnedChats, currentUid: uid)
    }

    @MainActor
    func setPinned(_ pinned: Bool, chatId: String, onFailure: @escaping @MainActor () -> Void) {
        pins.setPinned(pinned, chatId: chatId)
        savePins(onFailure: onFailure) { try await $0.setPinned(pinned, chatId: chatId, uid: $1) }
    }

    /// `shownOrder` has the chats in the grid.
    @MainActor
    func reorderPins(_ shownOrder: [String], onFailure: @escaping @MainActor () -> Void) {
        pins.reorder(shownOrder)
        let chatIds = pins.chatIds
        savePins(onFailure: onFailure) { try await $0.setOrder(chatIds, uid: $1) }
    }

    @MainActor
    func setPinnedColumns(_ columns: Int, onFailure: @escaping @MainActor () -> Void) {
        pins.columns = columns
        savePins(onFailure: onFailure) { try await $0.setColumns(columns, uid: $1) }
    }

    /// The change shows at once; when it can't be saved, it is taken back.
    @MainActor
    private func savePins(
        onFailure: @escaping @MainActor () -> Void,
        _ save: @escaping (PinnedChatsRepository, String) async throws -> Void
    ) {
        guard let uid = auth.userId else { return }
        Task {
            do {
                try await save(pinnedChatsRepository, uid)
            } catch {
                guard auth.userId == uid else { return }
                pins = savedPins
                onFailure()
            }
        }
    }

    /// Deletes the chat from the user's own list until its next message. The row goes away at
    /// once; when saving fails, the chat list listener brings it back.
    /// `chat` is as they saw it: a message that arrived since keeps it in the list.
    @MainActor
    func hideChat(_ chat: Chat, onFailure: @escaping @MainActor () -> Void) {
        guard let uid = auth.userId, let index = chatList.firstIndex(where: { $0.id == chat.id }) else { return }
        let time = chat.timeToHide
        chatList[index].hiddenAt[uid] = time ?? Date()
        updateWatch()
        PushNotificationService.shared.clearNotifications(openedChatId: chat.id)
        Task {
            do {
                try await chats.hide(chatId: chat.id, uid: uid, time: time)
            } catch {
                onFailure()
            }
        }
    }

    /// Opening a chat that was deleted from the list, such as from New Chat, brings it back.
    func unhideOpenedChat(_ chatId: String) {
        guard let uid = auth.userId else { return }
        guard chatListLoaded else {
            openedBeforeLoading = chatId
            return
        }
        guard chatList.contains(where: { $0.id == chatId && $0.isHidden(for: uid) }) else { return }
        // Not worth an error: the chat is open, and its next message brings it back too.
        Task { try? await chats.unhide(chatId: chatId, uid: uid) }
    }

    /// The profile listener shows the result. Not tied to the reaction itself: a count that
    /// can't be saved must never keep a reaction from being sent.
    func countReaction(_ tapback: Tapback) {
        guard let uid = auth.userId else { return }
        Task { try? await users.countReaction(tapback, uid: uid) }
    }

    /// The blocks listener shows the result.
    func setBlocked(_ blocked: Bool, uid: String) async throws {
        try await moderation.setBlocked(blocked, uid: uid)
    }

    /// `title` is the chat's name if it was ever loaded. Pass `notice: false` when the user left.
    func chatAccessLost(chatId: String, title: String?, notice: Bool = true) {
        guard auth.userId != nil else { return }
        // Leaving closes the chat before its listener reports the lost access.
        if closedChat?.chatId == chatId { return }
        closedChat = ClosedChat(
            chatId: chatId,
            notice: notice
                ? title.map { "You're no longer in “\($0)”." } ?? "That chat is no longer available."
                : nil
        )
    }

    /// `pendingPhoto` (an already-processed JPEG) is only used when creating the
    /// profile: it's uploaded first so photoURL can go into the initial write. A
    /// failed upload never blocks profile creation; it's reported afterwards.
    func saveProfile(
        displayName: String, chatDisplayName: String? = nil, avatarColor: String, bubbleTextColor: String?,
        pendingPhoto: Data? = nil
    ) async {
        guard let uid = auth.userId, let phone = auth.phoneNumber else {
            bannerError = UserRepositoryError.missingPhoneNumber.localizedDescription
            return
        }
        bannerError = nil
        let existing = profile
        var initialPhotoURL: String?
        var photoError: String?
        if existing == nil, let pendingPhoto {
            do {
                let url = try await users.uploadProfilePhoto(uid: uid, jpeg: pendingPhoto)
                await Self.primeAvatarCache(jpeg: pendingPhoto, url: url)
                initialPhotoURL = url
            } catch {
                photoError = "Your profile was saved, but the photo couldn't be uploaded: "
                    + error.localizedDescription + " You can add it later in Settings."
            }
        }
        do {
            try await users.saveProfile(
                uid: uid,
                phoneNumber: phone,
                displayName: displayName,
                chatDisplayName: chatDisplayName,
                avatarColor: avatarColor,
                bubbleTextColor: bubbleTextColor,
                existing: existing,
                initialPhotoURL: initialPhotoURL
            )
            if let photoError {
                profileError = photoError
            }
            let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing, existing.displayName != name {
                // Not worth an error: saving the birthday again also corrects the name.
                try? await EventRepository().renameProfileBirthday(uid: uid, to: name)
            }
        } catch {
            bannerError = error.localizedDescription
            if let initialPhotoURL {
                await users.deleteProfilePhoto(uid: uid, downloadURL: initialPhotoURL)
            }
        }
    }

    /// Saves what was changed in Settings as it closes. A failure shows on the chat list.
    @MainActor
    func saveProfileAfterClose(_ edit: ProfileEdit) async {
        await saveProfile(
            displayName: edit.displayName, chatDisplayName: edit.chatDisplayName,
            avatarColor: edit.avatarColor, bubbleTextColor: edit.bubbleTextColor
        )
        if let error = bannerError {
            bannerError = nil
            profileError = "Couldn't save your profile. \(error)"
        }
    }

    /// Uploads a new profile photo (already-processed JPEG) for an existing
    /// profile and points users/{uid} and publicProfiles/{uid} at it.
    func updateProfilePhoto(jpeg: Data) async {
        guard let uid = auth.userId, profile != nil else { return }
        isUpdatingPhoto = true
        defer { isUpdatingPhoto = false }
        bannerError = nil
        let previous = profile?.photoURL
        do {
            let url = try await users.uploadProfilePhoto(uid: uid, jpeg: jpeg)
            await Self.primeAvatarCache(jpeg: jpeg, url: url)
            do {
                try await users.setPhotoURL(uid: uid, photoURL: url)
            } catch {
                await users.deleteProfilePhoto(uid: uid, downloadURL: url)
                throw error
            }
            if let previous, previous != url {
                await users.deleteProfilePhoto(uid: uid, downloadURL: previous)
            }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    /// Our own new photo is already in memory; skip re-downloading it.
    @MainActor
    private static func primeAvatarCache(jpeg: Data, url: String) {
        guard let image = UIImage(data: jpeg) else { return }
        AvatarImageCache.shared.insert(image, for: url)
    }

    func removeProfilePhoto() async {
        guard let uid = auth.userId, let previous = profile?.photoURL else { return }
        isUpdatingPhoto = true
        defer { isUpdatingPhoto = false }
        bannerError = nil
        do {
            try await users.setPhotoURL(uid: uid, photoURL: nil)
            await users.deleteProfilePhoto(uid: uid, downloadURL: previous)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func title(for chat: Chat) -> String {
        ChatIdentity.displayTitle(for: chat, currentUid: auth.userId ?? "", profiles: publicProfiles)
    }

    func profile(for uid: String) -> PublicProfile? {
        PublicProfile.shown(for: uid, own: profile, publicProfiles: publicProfiles)
    }

    /// The name to show for `uid` in `chat`, or nil when it isn't known yet.
    func name(for uid: String, in chat: Chat?) -> String? {
        ChatDisplayName.name(for: uid, in: chat, profile: profile(for: uid))
    }

    /// The same for one of the user's chats by ID.
    func name(for uid: String, inChatId chatId: String) -> String? {
        name(for: uid, in: chatList.first { $0.id == chatId })
    }

    /// Loads public profiles for chat members.
    ///
    /// The chat list listener starts this from a plain Task inside a Firestore
    /// callback, which is not on the main actor, so after each await this can
    /// resume on a background thread. publicProfiles is observed by SwiftUI on
    /// the main thread, so every read and write of it here hops to the main
    /// actor. Mutating it off the main thread raced with the UI and crashed on
    /// launch (the dictionary write named in the crash logs).
    /// Ensures a live listener on each member's public card (one per uid per
    /// sign-in), so name, color, and photo changes are reflected everywhere.
    func prefetchProfiles(for chats: [Chat]) async {
        await prefetchProfiles(uids: Set(chats.flatMap(\.memberIds)))
    }

    func prefetchProfiles(uids ids: Set<String>) async {
        guard auth.userId != nil else { return }
        await ensurePublicProfileListeners(for: ids)
    }

    /// Starts the public-card listeners on the main actor, since prefetchProfiles
    /// can run off the main thread, and applies each update on the main actor so
    /// publicProfiles is never mutated off the main thread (the launch crash).
    @MainActor
    private func ensurePublicProfileListeners(for ids: Set<String>) {
        for uid in ids where publicProfileListeners[uid] == nil {
            publicProfileListeners[uid] = users.listenToPublicProfile(uid: uid) { [weak self] profile in
                Task { @MainActor in
                    guard let self, self.publicProfiles[uid] != profile else { return }
                    self.storePublicProfile(profile, uid: uid)
                }
            }
        }
    }

    @MainActor
    private func cachedPublicProfile(uid: String) -> PublicProfile? {
        publicProfiles[uid]
    }

    @MainActor
    private func storePublicProfile(_ profile: PublicProfile, uid: String) {
        publicProfiles[uid] = profile
        updateWatch()
    }

    /// The Apple Watch app shows the same chat list.
    private func updateWatch() {
        guard chatListLoaded, let uid = auth.userId else { return }
        let (chats, own, profiles) = (chatList, profile, publicProfiles)
        Task { @MainActor in
            WatchBridge.shared.update(uid: uid, chats: chats, own: own, profiles: profiles)
        }
    }

    func signOut() {
        Task {
            await PushNotificationService.shared.removeTokenForSignOut()
            try? auth.signOut()
            ChatKeys.shared.forget()
            await AlertSoundLibrary.shared.forgetCustomSounds()
            refreshForAuthChange()
            PushNotificationService.shared.updateBadge(count: 0)
        }
    }

    /// Takes a group the user just left off the list without waiting for the list's listener.
    func removeLeftChat(id: String) {
        chatList.removeAll { $0.id == id }
        if let uid = auth.userId { MessageDraftStore().remove(chatId: id, uid: uid) }
    }

    /// No profile means a new account, or one that was deleted without its sign-in: from
    /// another device, or by a deletion that stopped partway.
    private func resolveMissingProfile(uid: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let isDeleted = await self.users.isAccountDeleted(uid: uid)
            guard self.auth.userId == uid, self.profile == nil else { return }
            if isDeleted, self.accountDeletion == .idle {
                self.accountDeletion = .unfinished
            }
            self.profileLoaded = true
        }
    }

    /// Deletes this person's account and signs out. A failure stays on screen with a way to
    /// try again.
    @MainActor
    func deleteAccount() async {
        guard let uid = auth.userId, accountDeletion != .deleting else { return }
        accountDeletion = .deleting
        do {
            try await users.deleteMyAccount()
        } catch {
            guard auth.userId == uid else { return }
            accountDeletion = .failed(AccountDeletion.message(for: UserRepository.deletionFailure(for: error)))
            return
        }
        guard auth.userId == uid else { return }
        await PushNotificationService.shared.deleteDeviceToken()
        try? auth.signOut()
        ChatKeys.shared.forget()
        AlertSoundLibrary.shared.forgetCustomSounds()
        refreshForAuthChange()
        PushNotificationService.shared.updateBadge(count: 0)
    }

    /// Only while the profile is still there. After that, going back would mean an app
    /// without a profile.
    var canCancelAccountDeletion: Bool {
        if case .failed = accountDeletion { return profile != nil }
        return false
    }

    func cancelAccountDeletion() {
        guard canCancelAccountDeletion else { return }
        accountDeletion = .idle
    }

    /// Joins the group or declines. The invites listener also drops the answered invite.
    @MainActor
    func answer(_ invite: GroupInvite, accept: Bool) async throws {
        do {
            try await MemberDirectoryRepository().answerInvite(chatId: invite.chatId, accept: accept)
        } catch let error as MemberDirectoryError where error.failure == .inviteGone {
            groupInvites.removeAll { $0.id == invite.id }
            throw error
        }
        groupInvites.removeAll { $0.id == invite.id }
    }

    /// Signed in with a profile, so chats can be opened.
    var canOpenChats: Bool {
        auth.isSignedIn && profile != nil && accountDeletion == .idle
    }

    /// Opens the chat with the person in the link, or hands the link to Messages. The link is
    /// kept when this is cancelled, so it can be handled again.
    @MainActor
    func handleOpenedIMLink() async {
        guard let opened = openedIMLink else { return }
        var chatId: String?
        // Without a phone number, nobody has to be signed in to know it's for Messages.
        if opened.link.phoneNumber != nil {
            guard canOpenChats, let uid = auth.userId else { return }
            let destination = await opened.link.destination(ownPhone: auth.phoneNumber, ownUid: uid) {
                try await users.lookupPhone($0)
            }
            guard !Task.isCancelled else { return }
            switch destination {
            case .ownNumber:
                openedIMLink = nil
                return
            case .chat(let person):
                chatId = try? await chats.openOrCreateChat(
                    currentUid: uid, recipients: [person], groupTitle: nil
                ).id
                guard !Task.isCancelled else { return }
            case .messages:
                break
            }
        }
        openedIMLink = nil
        if let chatId {
            pendingChatId = chatId
        } else {
            await UIApplication.shared.open(opened.link.messagesURL)
        }
    }

    func consumePendingChatId() -> String? {
        let chatId = pendingChatId
        pendingChatId = nil
        return chatId
    }

    private func startChatListener(uid: String) {
        cancelChatRetry()
        attachChatListener(uid: uid)
    }

    private func attachChatListener(uid: String) {
        chatsListener?.remove()
        chatListenerUid = uid
        chatListenerGeneration += 1
        let generation = chatListenerGeneration
        // With the chat list, so pull to refresh and retries bring this back too.
        invitesListener?.remove()
        invitesListener = chats.listenToMyInvites(uid: uid) { [weak self] invites in
            guard let self, generation == self.chatListenerGeneration else { return }
            self.groupInvites = invites
        }
        chatsListener = chats.listenToChats(uid: uid, onChange: { [weak self] chats in
            guard let self, generation == self.chatListenerGeneration else { return }
            self.chatList = chats
            self.chatListLoaded = true
            if let opened = self.openedBeforeLoading {
                self.openedBeforeLoading = nil
                self.unhideOpenedChat(opened)
            }
            self.chatListError = nil
            self.chatListenerFailed = false
            self.chatRetryAttempt = 0
            self.cancelChatRetry()
            self.finishChatRefresh()
            self.updateBadge()
            self.updateWatch()
            // Not on every change to a chat, such as someone typing.
            let readAt = ReadReceiptLogic.readTimes(chats: chats, currentUid: uid)
            if readAt != self.clearedReadAt { self.clearReadNotifications() }
            Task { await self.prefetchProfiles(for: chats) }
        }, onError: { [weak self] error in
            guard let self, generation == self.chatListenerGeneration else { return }
            // Keep whatever chats we already have; just record the failure.
            self.chatListenerFailed = true
            self.chatListError = error.localizedDescription
            self.chatsListener?.remove()
            self.chatsListener = nil
            self.finishChatRefresh()
            self.scheduleChatRetry(uid: uid)
        })
    }

    /// Pull to refresh: re-attach the chat list listener and wait until it
    /// delivers chats or fails (or a timeout passes, so the spinner can't hang).
    func refreshChatList() async {
        guard let uid = auth.userId, profile != nil else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            chatRefreshWaiters.append(continuation)
            cancelChatRetry()
            attachChatListener(uid: uid)
            if chatRefreshWaiters.count == 1 {
                // Only the first waiter arms the timeout, so a second pull
                // can't extend how long the first one waits.
                chatRefreshTimeoutTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.finishChatRefresh()
                }
            }
        }
    }

    /// Called when the app returns to the foreground. If the chat list listener
    /// failed earlier, try again right away instead of waiting for the backoff.
    func retryChatListIfFailed() {
        guard chatListenerFailed, let uid = chatListenerUid, auth.userId == uid else { return }
        cancelChatRetry()
        attachChatListener(uid: uid)
    }

    /// Sets the app icon badge from the chat list. Also called when the app comes to the
    /// foreground, because a push may have set the badge after the list last changed.
    func updateBadge() {
        guard chatListLoaded, let uid = auth.userId else { return }
        PushNotificationService.shared.updateBadge(
            count: ReadReceiptLogic.badgeCount(chats: chatList, currentUid: uid)
        )
    }

    /// Removes notifications for messages read here or on another device. Also called when the
    /// app comes to the foreground, because pushes may have arrived since the list last changed.
    func clearReadNotifications() {
        guard chatListLoaded, let uid = auth.userId else { return }
        clearedReadAt = ReadReceiptLogic.readTimes(chats: chatList, currentUid: uid)
        PushNotificationService.shared.clearReadNotifications(readAt: clearedReadAt)
    }

    private func scheduleChatRetry(uid: String) {
        chatRetryTask?.cancel()
        let delay = min(2.0 * pow(2.0, Double(chatRetryAttempt)), 30.0)
        chatRetryAttempt += 1
        chatRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            guard self.chatListenerFailed,
                  self.chatListenerUid == uid,
                  self.auth.userId == uid else { return }
            self.attachChatListener(uid: uid)
        }
    }

    private func cancelChatRetry() {
        chatRetryTask?.cancel()
        chatRetryTask = nil
    }

    private func finishChatRefresh() {
        chatRefreshTimeoutTask?.cancel()
        chatRefreshTimeoutTask = nil
        let waiters = chatRefreshWaiters
        chatRefreshWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func stopListeners() {
        profileListener?.remove()
        chatsListener?.remove()
        blocksListener?.remove()
        blocksListener = nil
        bookmarksListener?.remove()
        bookmarksListener = nil
        pinsListener?.remove()
        pinsListener = nil
        pinnedUnread.stopAll()
        invitesListener?.remove()
        invitesListener = nil
        profileListener = nil
        chatsListener = nil
        chatListenerGeneration += 1
        chatListenerUid = nil
        cancelChatRetry()
        finishChatRefresh()
        publicProfileListeners.values.forEach { $0.remove() }
        publicProfileListeners = [:]
    }
}
