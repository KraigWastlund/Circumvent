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
            VStack(alignment: .leading, spacing: 20) {
                Spacer(minLength: 12)
                Image(systemName: "message.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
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
                Spacer()
            }
            .padding(24)
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
        }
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
