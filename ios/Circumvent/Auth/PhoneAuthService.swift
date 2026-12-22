import Foundation
import FirebaseAuth

enum PhoneAuthError: LocalizedError {
    case invalidPhone
    case missingVerification
    case invalidCode

    var errorDescription: String? {
        switch self {
        case .invalidPhone:
            return "Enter a valid phone number, including country code if it is outside the US."
        case .missingVerification:
            return "Request a new verification code and try again."
        case .invalidCode:
            return "Enter the 6-digit code from the text message."
        }
    }
}

final class PhoneAuthService {
    func sendCode(to rawPhone: String) async throws -> (e164: String, verificationId: String) {
        guard let e164 = PhoneNumberNormalizer.normalize(rawPhone) else {
            throw PhoneAuthError.invalidPhone
        }
        let verificationId = try await PhoneAuthProvider.provider().verifyPhoneNumber(e164, uiDelegate: nil)
        return (e164, verificationId)
    }

    func verify(verificationId: String?, code: String) async throws {
        guard let verificationId, !verificationId.isEmpty else {
            throw PhoneAuthError.missingVerification
        }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 6, trimmed.allSatisfy(\.isNumber) else {
            throw PhoneAuthError.invalidCode
        }
        let credential = PhoneAuthProvider.provider().credential(
            withVerificationID: verificationId,
            verificationCode: trimmed
        )
        _ = try await Auth.auth().signIn(with: credential)
    }
}
