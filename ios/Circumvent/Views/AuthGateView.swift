import SwiftUI

struct AuthGateView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "message.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.tint)
                Text("Circumvent")
                    .font(.largeTitle.bold())
                Text("Family messaging. Sign in with your phone number to continue.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Text("Phone SMS Auth is wired in a later milestone.")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding(24)
            .navigationTitle("Sign in")
        }
    }
}

#Preview {
    AuthGateView()
}
