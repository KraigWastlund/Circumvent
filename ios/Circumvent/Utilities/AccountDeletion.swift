import Foundation

/// Where deleting this person's own account stands. Anything but `.idle` replaces the whole
/// app with `AccountDeletionView`.
enum AccountDeletion: Equatable, Sendable {
    case idle
    case deleting
    case failed(String)
    /// The server started deleting this account earlier, or from another device, but its
    /// sign-in still works. It can only be finished.
    case unfinished

    static let warning = """
        This permanently deletes your profile, photo and phone number, and takes you out of \
        your groups. People won't be able to find you. Messages and photos you already sent \
        stay in other people's chats. This can't be undone.
        """

    /// Name shown for someone whose profile is gone. Matches DELETED_ACCOUNT_LABEL in the
    /// deleteMyAccount Cloud Function.
    static let deletedName = "Deleted account"

    enum Failure: Sendable {
        case connection, signedOut, notAvailable, other
    }

    static func message(for failure: Failure) -> String {
        switch failure {
        case .connection:
            return "Couldn't confirm that your account was deleted. Check your connection and try again."
        case .signedOut:
            return "Your sign-in has expired. Sign out, sign in again, then delete your account."
        case .notAvailable:
            return "Deleting your account isn't available right now. Try again later."
        case .other:
            return "Your account wasn't completely deleted. Try again."
        }
    }
}

extension PublicProfile {
    static func deletedAccount(uid: String) -> PublicProfile {
        PublicProfile(
            uid: uid,
            displayName: AccountDeletion.deletedName,
            avatarColor: "#8E8E93",
            updatedAt: .distantPast
        )
    }
}
