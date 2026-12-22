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
    private(set) var publicProfiles: [String: PublicProfile] = [:]
    var bannerError: String?
    var pendingChatId: String?

    private var profileListener: ListenerRegistration?
    private var chatsListener: ListenerRegistration?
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
        chatsListener?.remove()
        chatsListener = chats.listenToChats(uid: uid) { [weak self] chats in
            guard let self else { return }
            self.chatList = chats
            let uid = self.auth.userId ?? ""
            PushNotificationService.shared.updateBadge(
                count: ReadReceiptLogic.unreadChatCount(chats: chats, currentUid: uid)
            )
            Task { await self.prefetchProfiles(for: chats) }
        }
    }

    private func stopListeners() {
        profileListener?.remove()
        chatsListener?.remove()
        profileListener = nil
        chatsListener = nil
    }
}
