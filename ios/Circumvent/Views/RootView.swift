import SwiftUI

struct RootView: View {
    @Environment(AuthSession.self) private var authSession
    @Environment(AppSession.self) private var appSession

    var body: some View {
        Group {
            if !authSession.isSignedIn {
                AuthGateView()
            } else if !appSession.profileLoaded {
                ProgressView("Loading…")
            } else if appSession.needsProfileSetup {
                ProfileSetupView()
            } else {
                ChatListView()
            }
        }
        .onAppear { appSession.start() }
        .onChange(of: authSession.userId) { _, _ in
            appSession.refreshForAuthChange()
        }
    }
}

#Preview {
    let auth = AuthSession()
    RootView()
        .environment(auth)
        .environment(AppSession(auth: auth))
}
