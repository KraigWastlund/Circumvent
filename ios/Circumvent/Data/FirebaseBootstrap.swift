import Foundation
import FirebaseCore
import FirebaseFirestore

enum FirebaseBootstrap {
    static func configure() {
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
        let settings = FirestoreSettings()
        settings.cacheSettings = PersistentCacheSettings()
        Firestore.firestore().settings = settings
    }
}
