import Foundation
import FirebaseCore
import KraigFirebase
import FirebaseFirestore
import FirebaseStorage

enum FirebaseBootstrap {
    static func configure() {
        if FirebaseApp.app() == nil {
            // KraigKit's App Check factory (App Attest / DeviceCheck in Release on a device, the debug
            // provider in Debug), installed before configure like Boing does, so Send Feedback can get
            // its limited-use App Check token.
            KraigAppCheck.installDefaultFactory()
            FirebaseApp.configure()
            SharedSignIn.moveToSharedGroup()
        }
        // configure() runs on the main thread: App.init and didFinishLaunching.
        MainActor.assumeIsolated {
            AppDiagnostics.start()
        }
        let settings = FirestoreSettings()
        settings.cacheSettings = PersistentCacheSettings()
        Firestore.firestore().settings = settings
        // Fail uploads after a minute offline so the thread can offer Retry
        // instead of spinning for the SDK default of ten minutes.
        Storage.storage().maxUploadRetryTime = 60
    }
}
