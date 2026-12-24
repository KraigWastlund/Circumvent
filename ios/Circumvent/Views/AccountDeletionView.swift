import SwiftUI

/// Replaces the app while the account is being deleted, and stays until it's done or, if
/// nothing was deleted yet, until the person changes their mind.
struct AccountDeletionView: View {
    @Environment(AppSession.self) private var appSession

    var body: some View {
        VStack(spacing: 20) {
            switch appSession.accountDeletion {
            case .idle, .deleting:
                ProgressView()
                    .controlSize(.large)
                Text("Deleting your account…")
                    .font(.headline)
            case .failed(let message):
                retry(title: "Couldn't Finish Deleting", message: message, button: "Try Again")
            case .unfinished:
                retry(
                    title: "Finish Deleting Your Account",
                    message: "Your profile has been deleted, but some of your account may be left.",
                    button: "Finish Deleting"
                )
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appScreenBackground()
    }

    @ViewBuilder
    private func retry(title: String, message: String, button: String) -> some View {
        Image(systemName: "exclamationmark.triangle")
            .font(.largeTitle)
            .foregroundStyle(.orange)
            .accessibilityHidden(true)
        Text(title)
            .font(.title2.bold())
        Text(message)
            .foregroundStyle(Color.smallPrint)
        Button(button, role: .destructive) {
            Task { await appSession.deleteAccount() }
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("retryDeleteAccount")
        if appSession.canCancelAccountDeletion {
            Button("Not Now") { appSession.cancelAccountDeletion() }
        }
        Button("Sign Out") { appSession.signOut() }
    }
}
