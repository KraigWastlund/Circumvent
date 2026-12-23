import Foundation
import FirebaseFirestore
import FirebaseFunctions

struct ModerationError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// Blocking and reporting. Both are written by Cloud Functions; the app can only read the
/// list of people it blocked.
final class ModerationRepository: Sendable {
    private struct BlockRequest: Encodable, Sendable {
        let uid: String
        let blocked: Bool
    }

    private struct BlockResponse: Decodable, Sendable {
        let blocked: Bool
    }

    private struct ReportRequest: Encodable, Sendable {
        let chatId: String
        let uid: String
        let messageId: String?
        let reason: String
        let note: String
    }

    private struct ReportResponse: Decodable, Sendable {
        let reportId: String
    }

    /// The people `uid` blocked, oldest first. Errors keep the last list.
    func listenToBlockedUids(uid: String, onChange: @escaping ([String]) -> Void) -> ListenerRegistration {
        Firestore.firestore().collection("blocks").document(uid).addSnapshotListener { snapshot, _ in
            guard let snapshot else { return }
            onChange(snapshot.data()?["uids"] as? [String] ?? [])
        }
    }

    func setBlocked(_ blocked: Bool, uid: String) async throws {
        let callable = Functions.functions().httpsCallable(
            "setUserBlocked",
            requestAs: BlockRequest.self,
            responseAs: BlockResponse.self
        )
        do {
            _ = try await callable.call(BlockRequest(uid: uid, blocked: blocked))
        } catch {
            throw Self.mapped(error)
        }
    }

    func report(_ target: ReportTarget, reason: ReportReason, note: String) async throws {
        let callable = Functions.functions().httpsCallable(
            "reportUser",
            requestAs: ReportRequest.self,
            responseAs: ReportResponse.self
        )
        do {
            _ = try await callable.call(ReportRequest(
                chatId: target.chatId,
                uid: target.uid,
                messageId: target.messageId,
                reason: reason.rawValue,
                note: ReportTarget.note(note)
            ))
        } catch {
            throw Self.mapped(error)
        }
    }

    private static func mapped(_ error: Error) -> ModerationError {
        let nsError = error as NSError
        guard nsError.domain == FunctionsErrorDomain, let code = FunctionsErrorCode(rawValue: nsError.code) else {
            return ModerationError(message: error.localizedDescription)
        }
        switch code {
        case .unauthenticated:
            return ModerationError(message: "Sign in again to continue.")
        case .unavailable, .deadlineExceeded:
            return ModerationError(message: "Couldn't reach Yak Yak. Check your connection and try again.")
        case .invalidArgument, .failedPrecondition, .permissionDenied, .resourceExhausted:
            return ModerationError(message: nsError.localizedDescription)
        case .notFound where nsError.localizedDescription.uppercased() != "NOT FOUND"
            && nsError.localizedDescription.uppercased() != "NOT_FOUND":
            // A bare "NOT FOUND" means the function isn't deployed.
            return ModerationError(message: nsError.localizedDescription)
        default:
            return ModerationError(message: "Something went wrong. Try again.")
        }
    }
}
