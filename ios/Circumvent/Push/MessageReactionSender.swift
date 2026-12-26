import Foundation

/// Saves reactions picked outside the chat: in a notification, or on the watch.
@MainActor
enum MessageReactionSender {
    /// iOS gives about 30 seconds in the background.
    private static let timeout: TimeInterval = 20

    /// Returns false when the server refused it. Offline it stops waiting after a while; Firestore
    /// keeps the change and sends it later.
    static func set(_ tapback: Tapback?, chatId: String, messageId: String, uid: String) async -> Bool {
        await set(timeout: timeout) {
            try await ChatRepository().setReaction(chatId: chatId, messageId: messageId, uid: uid, tapback: tapback)
            // For the order of their quick reactions; not worth an error.
            if let tapback { Task { try? await UserRepository().countReaction(tapback, uid: uid) } }
        }
    }

    static func set(timeout: TimeInterval, save: @escaping () async throws -> Void) async -> Bool {
        let wait = Wait()
        var isRefused = false
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            wait.finish()
        }
        Task {
            do { try await save() } catch { isRefused = true }
            wait.finish()
        }
        await wait.value()
        timer.cancel()
        return !isRefused
    }
}
