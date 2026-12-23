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

    /// What the form says under the message. The kit's own failure text is only "Not sent", so each failure
    /// gets a plain sentence here. The kit still shows the error code below it, and keeps the typed message.
    nonisolated static func statusText(_ status: FeedbackFormStatus) -> String {
        guard case .failed(let error) = status else { return FeedbackFormStatus.plainText(status) }
        switch error {
        case .emptyMessage:
            return "Write a message first."
        case .rateLimited:
            return "Not sent. Too many reports in a short time. Your message is still here, so please try again later."
        case .unavailable:
            return "Not sent. Yak Yak couldn't reach the feedback service. Your message is still here. Check your connection and try again."
        case .appCheck:
            return "Not sent. Yak Yak couldn't confirm this copy of the app with the server. Your message is still here. Try again in a few minutes."
        case .invalid:
            return "Not sent. The server couldn't read this report. Your message is still here. Try shortening it or removing the screenshot."
        case .notConfigured, .rejected:
            return "Not sent. Something is wrong with feedback on our side. Your message is still here, so please try again later."
        }
    }
}

struct ChatterificFeedbackSheet: View {
    var body: some View {
        FeedbackFormView(
            sender: ChatterificFeedback.sender(),
            title: "Send Feedback",
            messagePrompt: "Found a bug or have an idea? Tell us. Your device model, iOS and app version are included, plus recent app logs while Crash Reports is on. Please don't include personal information.",
            sendTitle: "Send",
            statusText: ChatterificFeedback.statusText
        )
    }
}

// MARK: - Share Yak Yak

/// Settings > Share Yak Yak, through KraigKit's KraigShare, like the other apps' Share rows.
/// With no App Store id yet (AppLinks.appStoreID), the share carries the invitation text only.
@MainActor
enum ChatterificShare {
    static let kit = KraigShare(
        config: ShareLinkConfig(universalLinkHost: "", appStoreID: AppLinks.appStoreID ?? ""),
        log: AppDiagnostics.log
    )

    static func payload() -> SharePayload {
        SharePayload(
            title: "Chat with me on Yak Yak!",
            caption: "Join me on Yak Yak, a simple messaging app from KTW APPS LLC.",
            path: "/",
            altText: "Yak Yak app icon"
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
