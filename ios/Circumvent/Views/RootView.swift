import SwiftUI

struct RootView: View {
    @Environment(AuthSession.self) private var authSession
    @Environment(AppSession.self) private var appSession
    @Environment(MediaOutbox.self) private var mediaOutbox
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !authSession.isSignedIn {
                AuthGateView()
            } else if appSession.accountDeletion != .idle {
                AccountDeletionView()
            } else if !appSession.profileLoaded {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appScreenBackground()
            } else if appSession.needsProfileSetup {
                ProfileSetupView()
            } else {
                ChatListView()
            }
        }
        .onAppear { appSession.start() }
        .task(id: IMLinkTrigger(
            linkId: appSession.openedIMLink?.id,
            canOpenChats: appSession.canOpenChats,
            isActive: scenePhase == .active
        )) {
            // Not while the app is still opening or in the background: iOS may refuse to open Messages.
            if scenePhase == .active { await appSession.handleOpenedIMLink() }
        }
        .onChange(of: scenePhase) { _, phase in
            // A chat list listener that failed stays stopped; retry it when the
            // app comes back to the foreground.
            if phase == .active {
                appSession.retryChatListIfFailed()
                appSession.updateBadge()
                appSession.clearReadNotifications()
                if authSession.userId != nil { ChatKeys.shared.refresh() }
                AlertSoundLibrary.shared.retryIfNeeded()
                PlusStore.shared.retryComplimentaryIfFailed()
                Task { await PlusStore.shared.refresh() }
            }
        }
        .onChange(of: PlusStore.shared.status, initial: true) { _, status in
            AlertSoundLibrary.shared.setPlus(status)
        }
        .onChange(of: authSession.userId) { _, uid in
            // Signed out: the messages saved for search, link previews, message drafts,
            // pinned chats and unsent notification replies go too.
            if uid == nil {
                MessageSearchStore().removeAll()
                LinkPreviewStore.shared.removeAll()
                NotificationReplySender.shared.forgetAll()
                MessageDraftStore().removeAll()
                PinnedChatsStore().removeAll()
            }
            mediaOutbox.discardAll()
            appSession.refreshForAuthChange()
        }
    }
}

/// What handling an opened `im:` link waits for.
private struct IMLinkTrigger: Equatable {
    var linkId: UUID?
    var canOpenChats: Bool
    var isActive: Bool
}

#Preview {
    let auth = AuthSession()
    RootView()
        .environment(auth)
        .environment(AppSession(auth: auth))
        .environment(MediaOutbox())
}
