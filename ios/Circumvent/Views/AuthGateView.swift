import SwiftUI

struct AuthGateView: View {
    @State private var phoneInput = ""
    @State private var verificationId: String?
    @State private var pendingPhone: String?
    @State private var code = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    private let authService = PhoneAuthService()

    var body: some View {
        NavigationStack {
            // Fills the screen when it fits; scrolls on small phones, with large text or the keyboard up.
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Spacer(minLength: 12)
                        appIcon
                            .frame(maxWidth: .infinity)
                        Text("Yak Yak")
                            .font(.largeTitle.bold())
                            .frame(maxWidth: .infinity)
                        Text(verificationId == nil
                             ? "Sign in with your phone number. US numbers can be entered without +1."
                             : "Enter the 6-digit code sent to \(PhoneNumberNormalizer.prettyE164(pendingPhone ?? "")).")
                            .foregroundStyle(Color.smallPrint)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)

                        if verificationId == nil {
                            phoneForm
                        } else {
                            codeForm
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        if let infoMessage {
                            Text(infoMessage)
                                .font(.footnote)
                                .foregroundStyle(Color.smallPrint)
                        }
                        Spacer(minLength: 12)
                        legalLinks
                            .frame(maxWidth: .infinity)
                    }
                    .padding(24)
                    .frame(minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var appIcon: some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        return Image("YakYakIcon")
            .resizable()
            .frame(width: 96, height: 96)
            .clipShape(shape)
            // The icon is nearly black, so it needs an edge in dark mode.
            .overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
            .accessibilityHidden(true)
    }

    /// Side by side, or stacked when large text doesn't fit.
    private var legalLinks: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) { termsLink; privacyLink }
            VStack(spacing: 0) { termsLink; privacyLink }
        }
        .font(.footnote)
        // The accent color is too dim on black.
        .foregroundStyle(Color.primary)
    }

    private var termsLink: some View {
        Link(destination: AppLinks.termsOfUseURL) {
            Text("Terms of Use")
                .underline()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("signInTermsOfUse")
    }

    private var privacyLink: some View {
        Link(destination: AppLinks.privacyPolicyURL) {
            Text("Privacy Policy")
                .underline()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("signInPrivacyPolicy")
    }

    private var phoneForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Phone number", text: $phoneInput)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: phoneInput) { _, newValue in
                    if !newValue.hasPrefix("+") {
                        phoneInput = PhoneNumberNormalizer.formatForDisplay(newValue)
                    }
                }
            Button(action: sendCode) {
                workingLabel("Send code")
            }
            .buttonStyle(.borderedProminent)
            .tint(.accentFill)
            .disabled(isWorking || PhoneNumberNormalizer.normalize(phoneInput) == nil)
        }
    }

    private var codeForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("6-digit code", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: code) { _, newValue in
                    code = String(newValue.filter(\.isNumber).prefix(6))
                }
            Button(action: verifyCode) {
                workingLabel("Verify")
            }
            .buttonStyle(.borderedProminent)
            .tint(.accentFill)
            .disabled(isWorking || code.count != 6)
            HStack {
                Button("Back") {
                    verificationId = nil
                    code = ""
                    errorMessage = nil
                    infoMessage = nil
                }
                Spacer()
                Button("Resend code", action: sendCode)
                    .disabled(isWorking)
            }
        }
    }

    private func workingLabel(_ title: String) -> some View {
        HStack {
            if isWorking { ProgressView().tint(.white) }
            Text(title).frame(maxWidth: .infinity)
        }
    }

    private func sendCode() {
        errorMessage = nil
        infoMessage = nil
        isWorking = true
        Task {
            do {
                let result = try await authService.sendCode(to: phoneInput)
                verificationId = result.verificationId
                pendingPhone = result.e164
                infoMessage = "A verification code is on the way."
            } catch {
                errorMessage = PhoneAuthErrorMessage.forSendingCode(error)
            }
            isWorking = false
        }
    }

    private func verifyCode() {
        errorMessage = nil
        infoMessage = nil
        isWorking = true
        Task {
            do {
                try await authService.verify(verificationId: verificationId, code: code)
            } catch {
                errorMessage = PhoneAuthErrorMessage.forVerifyingCode(error)
            }
            isWorking = false
        }
    }
}

#Preview {
    AuthGateView()
}
