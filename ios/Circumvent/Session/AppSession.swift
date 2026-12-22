import Foundation
import Observation
import UIKit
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
    /// Photo problems from profile setup that should surface after the setup
    /// screen has been replaced by the chat list.
    var profilePhotoError: String?
    private(set) var isUpdatingPhoto = false
    var pendingChatId: String?

    private var profileListener: ListenerRegistration?
    private var chatsListener: ListenerRegistration?
    private var publicProfileListeners: [String: ListenerRegistration] = [:]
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
        profilePhotoError = nil
        isUpdatingPhoto = false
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

    /// `pendingPhoto` (an already-processed JPEG) is only used when creating the
    /// profile: it's uploaded first so photoURL can go into the initial write. A
    /// failed upload never blocks profile creation; it's reported afterwards.
    func saveProfile(displayName: String, avatarColor: String, pendingPhoto: Data? = nil) async {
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
                avatarColor: avatarColor,
                existing: existing,
                initialPhotoURL: initialPhotoURL
            )
            if let photoError {
                profilePhotoError = photoError
            }
        } catch {
            bannerError = error.localizedDescription
            if let initialPhotoURL {
                await users.deleteProfilePhoto(uid: uid, downloadURL: initialPhotoURL)
            }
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
        publicProfiles[uid]
    }

    /// Ensures a live listener on each member's public card (one per uid per
    /// sign-in), so name, color, and photo changes are reflected everywhere.
    func prefetchProfiles(for chats: [Chat]) async {
        guard auth.userId != nil else { return }
        let ids = Set(chats.flatMap(\.memberIds))
        for uid in ids where publicProfileListeners[uid] == nil {
            publicProfileListeners[uid] = users.listenToPublicProfile(uid: uid) { [weak self] profile in
                guard let self, self.publicProfiles[uid] != profile else { return }
                self.publicProfiles[uid] = profile
            }
        }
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
        publicProfileListeners.values.forEach { $0.remove() }
        publicProfileListeners = [:]
    }
}
