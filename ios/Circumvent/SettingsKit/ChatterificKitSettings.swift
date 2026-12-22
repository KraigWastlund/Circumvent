import KraigFeedback
import KraigLogging
import KraigMoreApps
import KraigShare
import SwiftUI

// MARK: - Send Feedback

/// Settings > Send Feedback, through KraigKit's KraigFeedback, set up like Boing and RideSpeed:
/// the kit's form and sender, the kit's UserDefaults store (rate-limit id rotates after an hour idle),
/// and the callable feedbackToGithub in the app's own Firebase project.
@MainActor
enum ChatterificFeedback {
    static let functionName = "feedbackToGithub"
    static let storePrefix = "com.ktw.circumvent.feedback."
    static let rateLimitKeyIdleInterval: TimeInterval = 60 * 60

    private static var sharedSender: FeedbackSender?

    static func sender() -> FeedbackSender {
        if let sharedSender { return sharedSender }
        let sender = FeedbackSender(
            log: AppDiagnostics.log,
            transport: CallableFeedbackTransport(functionName: functionName),
            store: UserDefaultsFeedbackStore(prefix: storePrefix, idleInterval: rateLimitKeyIdleInterval),
            device: FeedbackContext.deviceInfo(),
            logLines: {
                // Recent redacted log lines go with the report only while Crash Reports is on, like Boing.
                AppDiagnostics.crashReportsEnabled ? FeedbackMessage.lines(from: AppDiagnostics.log) : []
            }
        )
        sharedSender = sender
        return sender
    }
}

struct ChatterificFeedbackSheet: View {
    var body: some View {
        FeedbackFormView(
            sender: ChatterificFeedback.sender(),
            title: "Send Feedback",
            messagePrompt: "Found a bug or have an idea? Tell us. Your device model, iOS and app version are included, plus recent app logs while Crash Reports is on. Please don't include personal information.",
            sendTitle: "Send"
        )
    }
}

// MARK: - Share Chatterific

/// Settings > Share Chatterific, through KraigKit's KraigShare, like the other apps' Share rows.
/// With no App Store id yet (AppLinks.appStoreID), the share carries the invitation text only.
@MainActor
enum ChatterificShare {
    static let kit = KraigShare(
        config: ShareLinkConfig(universalLinkHost: "", appStoreID: AppLinks.appStoreID ?? ""),
        log: AppDiagnostics.log
    )

    static func payload() -> SharePayload {
        SharePayload(
            title: "Chat with me on Chatterific!",
            caption: "Join me on Chatterific, a simple messaging app from KTW APPS LLC.",
            path: "/",
            altText: "Chatterific app icon"
        )
    }

    static func share() {
        AppDiagnostics.log.info("share: settings share tapped (app store id \(AppLinks.appStoreID ?? "none", privacy: .public))", category: .ui)
        kit.share(payload: payload())
    }
}

// MARK: - More Apps

/// Settings > More Apps: KraigKit's list of Kraig's other apps (Lost in Spacey, RideSpeed, Boing).
struct ChatterificMoreAppsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MoreAppsView(sourceSlug: "chatterific")
                .navigationTitle("More Apps")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
