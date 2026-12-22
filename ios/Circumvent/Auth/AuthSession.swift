import Foundation
import Observation
import FirebaseCore
import FirebaseAuth

@Observable
final class AuthSession {
    private(set) var userId: String?
    private var handle: AuthStateDidChangeListenerHandle?

    var isSignedIn: Bool { userId != nil }

    init() {
        guard FirebaseApp.app() != nil else {
            userId = nil
            return
        }
        userId = Auth.auth().currentUser?.uid
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            self?.userId = user?.uid
        }
    }

    deinit {
        if let handle {
            Auth.auth().removeStateDidChangeListener(handle)
        }
    }

    func signOut() throws {
        try Auth.auth().signOut()
    }
}
