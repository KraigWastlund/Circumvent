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

    private var profileListener: ListenerRegistration?
    private var chatsListener: ListenerRegistration?

    init(auth: AuthSession) {
        self.auth = auth
    }

    var needsProfileSetup: Bool {
        auth.isSignedIn && profileLoaded && profile == nil
    }

    func start() {
        refreshForAuthChange()
    }

    func refreshForAuthChange() {
        stopListeners()
        profile = nil
        profileLoaded = false
        chatList = []
        publicProfiles = [:]
        bannerError = nil

        guard let uid = auth.userId else {
            profileLoaded = true
            return
        }

        profileListener = users.listenToProfile(uid: uid) { [weak self] profile in
            guard let self else { return }
            self.profile = profile
            self.profileLoaded = true
            if profile != nil {
                self.startChatListener(uid: uid)
            }
        }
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

    func prefetchProfiles(for chats: [Chat]) async {
        let ids = Set(chats.flatMap(\.memberIds))
        for uid in ids where publicProfiles[uid] == nil {
            if let profile = try? await users.fetchPublicProfile(uid: uid) {
                publicProfiles[uid] = profile
            }
        }
    }

    func signOut() {
        try? auth.signOut()
        refreshForAuthChange()
    }

    private func startChatListener(uid: String) {
        chatsListener?.remove()
        chatsListener = chats.listenToChats(uid: uid) { [weak self] chats in
            guard let self else { return }
            self.chatList = chats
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
