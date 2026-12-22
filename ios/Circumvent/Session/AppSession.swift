import Foundation
import Observation
import FirebaseFirestore

@Observable
final class AppSession {
    let auth: AuthSession
    private let users = UserRepository()
    private let chats = ChatRepository()

    private(set) var profile: UserProfile?
    private(set) var profileLoaded = false
    private(set) var chatList: [Chat] = []
    /// Set when the chat list listener fails, so the list isn't mistaken for
    /// "no chats". Cleared when the listener delivers chats again.
    private(set) var chatListError: String?
    /// True once the chat list listener has delivered a snapshot this sign-in.
    private(set) var chatListLoaded = false
    private(set) var publicProfiles: [String: PublicProfile] = [:]
    var bannerError: String?
    var pendingChatId: String?

    private var profileListener: ListenerRegistration?
    private var chatsListener: ListenerRegistration?
    private var chatListenerUid: String?
    /// Bumped whenever the chat listener is (re)started or stopped, so callbacks
    /// from an older listener are ignored.
    private var chatListenerGeneration = 0
    private var chatListenerFailed = false
    private var chatRetryAttempt = 0
    private var chatRetryTask: Task<Void, Never>?
    private var chatRefreshWaiters: [CheckedContinuation<Void, Never>] = []
    private var chatRefreshTimeoutTask: Task<Void, Never>?
    private var didRegisterForPush = false

    init(auth: AuthSession) {
        self.auth = auth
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
        chatListError = nil
        chatListLoaded = false
        chatListenerUid = nil
        chatListenerFailed = false
        cancelChatRetry()
        chatRetryAttempt = 0
        publicProfiles = [:]
        bannerError = nil
        didRegisterForPush = false

        guard let uid = auth.userId else {
            profileLoaded = true
            return
        }

        profileListener = users.listenToProfile(uid: uid, onChange: { [weak self] profile in
            guard let self else { return }
            self.profile = profile
            self.profileLoaded = true
            if profile != nil {
                self.startChatListener(uid: uid)
                // Register once per sign-in. Doing it on every profile snapshot
                // rewrote the push token (and updatedAt) each time the profile
                // document changed, which fed back into this listener.
                if !self.didRegisterForPush {
                    self.didRegisterForPush = true
                    PushNotificationService.shared.registerAfterSignIn()
                }
            }
        }, onUnresolved: { [weak self] in
            guard let self else { return }
            // Listener error or undecodable existing profile: keep whatever profile
            // we already have, but stop showing the loading screen indefinitely.
            self.profileLoaded = true
        })
    }

    func saveProfile(displayName: String, avatarColor: String) async {
        guard let uid = auth.userId, let phone = auth.phoneNumber else {
            bannerError = UserRepositoryError.missingPhoneNumber.localizedDescription
            return
        }
        do {
            try await users.saveProfile(
                uid: uid,
                phoneNumber: phone,
                displayName: displayName,
                avatarColor: avatarColor,
                existing: profile
            )
        } catch {
            bannerError = error.localizedDescription
        }
    }

    func title(for chat: Chat) -> String {
        ChatIdentity.displayTitle(for: chat, currentUid: auth.userId ?? "", profiles: publicProfiles)
    }

    func profile(for uid: String) -> PublicProfile? {
        publicProfiles[uid]
    }

    /// Loads public profiles for chat members that aren't cached yet.
    ///
    /// The chat list listener starts this from a plain Task inside a Firestore
    /// callback, which is not on the main actor, so after each await this can
    /// resume on a background thread. publicProfiles is observed by SwiftUI on
    /// the main thread, so every read and write of it here hops to the main
    /// actor. Mutating it off the main thread raced with the UI and crashed on
    /// launch (the dictionary write named in the crash logs).
    func prefetchProfiles(for chats: [Chat]) async {
        let ids = Set(chats.flatMap(\.memberIds))
        for uid in ids {
            guard await cachedPublicProfile(uid: uid) == nil else { continue }
            if let profile = try? await users.fetchPublicProfile(uid: uid) {
                await storePublicProfile(profile, uid: uid)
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
    }

    func signOut() {
        Task {
            await PushNotificationService.shared.removeTokenForSignOut()
            try? auth.signOut()
            refreshForAuthChange()
            PushNotificationService.shared.updateBadge(count: 0)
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
        chatsListener = chats.listenToChats(uid: uid, onChange: { [weak self] chats in
            guard let self, generation == self.chatListenerGeneration else { return }
            self.chatList = chats
            self.chatListLoaded = true
            self.chatListError = nil
            self.chatListenerFailed = false
            self.chatRetryAttempt = 0
            self.cancelChatRetry()
            self.finishChatRefresh()
            let uid = self.auth.userId ?? ""
            PushNotificationService.shared.updateBadge(
                count: ReadReceiptLogic.unreadChatCount(chats: chats, currentUid: uid)
            )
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
        profileListener = nil
        chatsListener = nil
        chatListenerGeneration += 1
        chatListenerUid = nil
        cancelChatRetry()
        finishChatRefresh()
    }
}
