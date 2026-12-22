import Foundation
import FirebaseCore
import FirebaseFirestore
import FirebaseStorage

enum FirebaseBootstrap {
    static func configure() {
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
        let settings = FirestoreSettings()
        settings.cacheSettings = PersistentCacheSettings()
        Firestore.firestore().settings = settings
        // Fail uploads after a minute offline so the thread can offer Retry
        // instead of spinning for the SDK default of ten minutes.
        Storage.storage().maxUploadRetryTime = 60
    }
}
