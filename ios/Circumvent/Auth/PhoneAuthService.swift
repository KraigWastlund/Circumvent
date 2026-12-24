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

/// Turns sign-in errors into short, plain messages. Firebase's own text is written for developers.
enum PhoneAuthErrorMessage {
    static let wrongCode = "That code isn't right. Check the text message and try again."
    static let expiredCode = "That code has expired. Tap Resend code to get a new one."
    static let tooManyTries = "Too many tries. Wait a while, then try again."
    static let noConnection = "Can't connect. Check your internet connection and try again."
    static let badPhoneNumber = "That phone number isn't right. Check it and try again."
    static let cancelled = "Sign-in was cancelled. Try again."
    static let accountDisabled = "This account has been turned off."
    static let sendFailed = "We couldn't send a code. Try again in a few minutes."
    static let verifyFailed = "We couldn't sign you in. Try again in a few minutes."

    static func forSendingCode(_ error: Error) -> String {
        message(for: error) ?? sendFailed
    }

    static func forVerifyingCode(_ error: Error) -> String {
        message(for: error) ?? verifyFailed
    }

    private static func message(for error: Error) -> String? {
        if let error = error as? PhoneAuthError {
            return error.errorDescription
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return noConnection
        }
        if nsError.domain == AuthErrors.domain, let code = AuthErrorCode(rawValue: nsError.code) {
            switch code {
            case .invalidVerificationCode, .missingVerificationCode:
                return wrongCode
            case .sessionExpired, .invalidVerificationID, .missingVerificationID:
                return expiredCode
            case .tooManyRequests, .quotaExceeded:
                return tooManyTries
            case .networkError, .webNetworkRequestFailed:
                return noConnection
            case .invalidPhoneNumber, .missingPhoneNumber:
                return badPhoneNumber
            case .webContextCancelled:
                return cancelled
            case .userDisabled:
                return accountDisabled
            default:
                break
            }
        }
        // Firebase can wrap the real cause, such as a lost connection, in a general error.
        return (nsError.userInfo[NSUnderlyingErrorKey] as? Error).flatMap(message(for:))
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
