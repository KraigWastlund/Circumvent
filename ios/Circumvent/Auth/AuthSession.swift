import Foundation
import Observation
import FirebaseCore
import FirebaseAuth

@Observable
final class AuthSession {
    private(set) var userId: String?
    private(set) var phoneNumber: String?
    private var handle: AuthStateDidChangeListenerHandle?

    var isSignedIn: Bool { userId != nil }

    init() {
        guard FirebaseApp.app() != nil else {
            userId = nil
            phoneNumber = nil
            return
        }
        apply(Auth.auth().currentUser)
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            self?.apply(user)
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

    private func apply(_ user: User?) {
        userId = user?.uid
        phoneNumber = user?.phoneNumber
    }
}
