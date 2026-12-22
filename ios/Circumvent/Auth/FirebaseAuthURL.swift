import Foundation
import FirebaseAuth

enum FirebaseAuthURL {
    static func canHandle(_ url: URL) -> Bool {
        Auth.auth().canHandle(url)
    }
}
