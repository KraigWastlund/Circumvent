import Foundation
import FirebaseFunctions

/// Thrown by `MemberDirectoryRepository`; the description is user-facing copy.
struct MemberDirectoryError: LocalizedError, Equatable {
    let failure: MemberDirectoryFailure
    var errorDescription: String? { failure.message }
}

/// Name search and add-by-uid go through Cloud Functions so the client never
/// lists `publicProfiles` and never learns the added person's phone number.
final class MemberDirectoryRepository: Sendable {
    private struct SearchRequest: Encodable, Sendable {
        let query: String
    }

    private struct SearchResponse: Decodable, Sendable {
        let results: [DirectoryPerson]
    }

    private struct AddMemberRequest: Encodable, Sendable {
        let chatId: String
        let uid: String
    }

    private struct AddMemberResponse: Decodable, Sendable {
        let added: Bool
    }

    private var functions: Functions { Functions.functions() }

    func searchByName(_ query: String) async throws -> [DirectoryPerson] {
        let callable = functions.httpsCallable(
            "searchUsersByName",
            requestAs: SearchRequest.self,
            responseAs: SearchResponse.self
        )
        do {
            return try await callable.call(SearchRequest(query: query)).results
        } catch {
            throw Self.mapped(error, operation: .search)
        }
    }

    func addGroupMember(chatId: String, uid: String) async throws {
        let callable = functions.httpsCallable(
            "addGroupMemberByUid",
            requestAs: AddMemberRequest.self,
            responseAs: AddMemberResponse.self
        )
        do {
            _ = try await callable.call(AddMemberRequest(chatId: chatId, uid: uid))
        } catch {
            throw Self.mapped(error, operation: .add)
        }
    }

    private enum Operation { case search, add }

    private static func mapped(_ error: Error, operation: Operation) -> MemberDirectoryError {
        let nsError = error as NSError
        guard nsError.domain == FunctionsErrorDomain,
              let code = FunctionsErrorCode(rawValue: nsError.code) else {
            return MemberDirectoryError(failure: .other(error.localizedDescription))
        }
        let serverMessage = nsError.localizedDescription
        switch code {
        case .unauthenticated:
            return MemberDirectoryError(failure: .signedOut)
        case .resourceExhausted:
            return MemberDirectoryError(failure: .rateLimited)
        case .alreadyExists:
            return MemberDirectoryError(failure: .alreadyMember)
        case .permissionDenied:
            return MemberDirectoryError(failure: .notAMember)
        case .notFound:
            // For search, NOT_FOUND means the function itself isn't deployed.
            return MemberDirectoryError(failure: operation == .add
                ? .personNotFound
                : .other("Name search isn't available yet."))
        case .unavailable, .deadlineExceeded:
            return MemberDirectoryError(failure: .unavailable)
        case .failedPrecondition, .invalidArgument:
            return MemberDirectoryError(failure: .server(serverMessage))
        default:
            return MemberDirectoryError(failure: .other(
                operation == .search
                    ? "Search failed. Try again."
                    : "Couldn't add that person. Try again."
            ))
        }
    }
}
