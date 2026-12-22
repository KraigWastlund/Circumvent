import SwiftUI
import FirebaseCore

@main
struct CircumventApp: App {
    @State private var authSession: AuthSession

    init() {
        FirebaseApp.configure()
        _authSession = State(initialValue: AuthSession())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(authSession)
        }
    }
}
