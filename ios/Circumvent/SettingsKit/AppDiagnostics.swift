import Foundation
import UIKit
import KraigCrashlytics
import KraigLogging

/// Chatterific's log categories (the os.Logger category, also shown in Crashlytics breadcrumbs).
extension LogCategory {
    static let lifecycle: LogCategory = "lifecycle"
    static let ui: LogCategory = "ui"
    static let diagnostics: LogCategory = "diagnostics"
}

/// Logging and crash reporting through KraigKit, wired the way Boing, RideSpeed and Lost in Spacey do it:
/// KraigLogging's Log with KraigCrashlytics' CrashlyticsSink, and the Crash Reports opt-out Boing shows in Settings.
enum AppDiagnostics {
    static let subsystem = "com.ktw.circumvent"

    /// Settings > Crash Reports. On unless the person switched it off.
    static let crashReportsDefaultsKey = "com.ktw.circumvent.diagnostics.crashReportsEnabled"

    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// The shared logger. Safe from any thread. Keeps the recent redacted lines that Send Feedback attaches.
    static let log = Log(subsystem: subsystem, minimumLevel: isDebugBuild ? .debug : .info, recentEntryLimit: 200)

    static let crashlytics = CrashlyticsSink()

    private static var started = false

    static var crashReportsEnabled: Bool {
        UserDefaults.standard.object(forKey: crashReportsDefaultsKey) as? Bool ?? true
    }

    /// Call after Firebase is configured, on the main thread. Safe to call again.
    @MainActor
    static func start() {
        guard !started else { return }
        started = true
        log.addSink(crashlytics)
        applyCrashReportsSetting()
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        log.info("launch: Chatterific \(version, privacy: .public) (\(build, privacy: .public)) iOS \(UIDevice.current.systemVersion, privacy: .public) debug=\(isDebugBuild)",
                 category: .lifecycle)
    }

    /// Settings > Crash Reports. Saves the choice and applies it to Crashlytics now.
    static func setCrashReportsEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: crashReportsDefaultsKey)
        log.info("settings: crash reports \(enabled ? "on" : "off", privacy: .public)", category: .ui)
        applyCrashReportsSetting()
    }

    /// Collection is on only in a Release build, outside tests, when the person hasn't opted out.
    /// The Info.plist's FirebaseCrashlyticsCollectionEnabled = NO covers the very first launch.
    private static func applyCrashReportsSetting() {
        crashlytics.applyCollectionPolicy(userOptOut: !crashReportsEnabled, log: log)
        // Like Boing: no user id on crash reports.
        crashlytics.setUserID(nil)
    }
}
