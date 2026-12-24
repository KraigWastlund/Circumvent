import SwiftUI
import FirebaseCore

@main
struct CircumventApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var authSession: AuthSession
    @State private var appSession: AppSession
    @State private var mediaOutbox = MediaOutbox()

    init() {
        FirebaseBootstrap.configure()
        let auth = AuthSession()
        _authSession = State(initialValue: auth)
        _appSession = State(initialValue: AppSession(auth: auth))
        Task { @MainActor in await PlusStore.shared.start() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .appliesAppAppearance()
                .environment(authSession)
                .environment(appSession)
                .environment(mediaOutbox)
                .onOpenURL { url in
                    if let code = JoinLink.code(from: url) {
                        appSession.openedJoinLink = OpenedJoinLink(code: code)
                    } else if let link = IMLink(url: url) {
                        appSession.openedIMLink = OpenedIMLink(link: link)
                    } else {
                        _ = AuthURLHandler.handle(url)
                    }
                }
        }
    }
}

enum AuthURLHandler {
    static func handle(_ url: URL) -> Bool {
        FirebaseAuthURL.canHandle(url)
    }
}
