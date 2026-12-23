import Foundation
import FirebaseFunctions

/// Thrown by `MemberDirectoryRepository`; the description is user-facing copy.
struct MemberDirectoryError: LocalizedError, Equatable {
    let failure: MemberDirectoryFailure
    var errorDescription: String? { failure.message }
}

/// Name search, creating groups and group invites go through Cloud Functions, so the client
/// never lists `publicProfiles` or learns a phone number, and nobody can be put in a group
/// without accepting.
final class MemberDirectoryRepository: Sendable {
    private struct SearchRequest: Encodable, Sendable {
        let query: String
    }

    private struct SearchResponse: Decodable, Sendable {
        let results: [DirectoryPerson]
    }

    private struct CreateGroupRequest: Encodable, Sendable {
        let title: String
        let uids: [String]
    }

    private struct CreateGroupResponse: Decodable, Sendable {
        let chatId: String
    }

    private struct InviteRequest: Encodable, Sendable {
        let chatId: String
        let uids: [String]
    }

    private struct InviteResponse: Decodable, Sendable {
        let invited: [String]
    }

    private struct InviteAnswer: Encodable, Sendable {
        let chatId: String
        let accept: Bool
    }

    private struct InviteAnswerResponse: Decodable, Sendable {
        let joined: Bool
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

    /// Creates a group with only the caller in it, invites `uids`, and returns the chat's id.
    func createGroup(title: String, uids: [String]) async throws -> String {
        let callable = functions.httpsCallable(
            "createGroup",
            requestAs: CreateGroupRequest.self,
            responseAs: CreateGroupResponse.self
        )
        do {
            return try await callable.call(CreateGroupRequest(title: title, uids: uids)).chatId
        } catch {
            throw Self.mapped(error, operation: .invite)
        }
    }

    /// Invites someone to a group. They become a member only if they accept.
    func invite(chatId: String, uid: String) async throws {
        let callable = functions.httpsCallable(
            "inviteToGroup",
            requestAs: InviteRequest.self,
            responseAs: InviteResponse.self
        )
        do {
            _ = try await callable.call(InviteRequest(chatId: chatId, uids: [uid]))
        } catch {
            throw Self.mapped(error, operation: .invite)
        }
    }

    /// Joins the group, or declines the invite.
    func answerInvite(chatId: String, accept: Bool) async throws {
        let callable = functions.httpsCallable(
            "respondToGroupInvite",
            requestAs: InviteAnswer.self,
            responseAs: InviteAnswerResponse.self
        )
        do {
            _ = try await callable.call(InviteAnswer(chatId: chatId, accept: accept))
        } catch {
            throw Self.mapped(error, operation: .answer)
        }
    }

    private enum Operation { case search, invite, answer }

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
            return MemberDirectoryError(failure: operation == .search ? .rateLimited : .server(serverMessage))
        case .alreadyExists:
            return MemberDirectoryError(failure: .alreadyMember)
        case .permissionDenied:
            return MemberDirectoryError(failure: .notAMember)
        case .notFound:
            // For search, NOT_FOUND means the function itself isn't deployed.
            switch operation {
            case .search: return MemberDirectoryError(failure: .other("Name search isn't available yet."))
            case .invite: return MemberDirectoryError(failure: .personNotFound)
            case .answer: return MemberDirectoryError(failure: .inviteGone)
            }
        case .unavailable, .deadlineExceeded:
            return MemberDirectoryError(failure: .unavailable)
        case .failedPrecondition, .invalidArgument:
            return MemberDirectoryError(failure: .server(serverMessage))
        default:
            switch operation {
            case .search: return MemberDirectoryError(failure: .other("Search failed. Try again."))
            case .invite: return MemberDirectoryError(failure: .other("Couldn't send the invite. Try again."))
            case .answer: return MemberDirectoryError(failure: .other("Couldn't answer the invite. Try again."))
            }
        }
    }
}
