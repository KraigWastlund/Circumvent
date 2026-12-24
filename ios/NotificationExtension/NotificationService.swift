import Intents
import UserNotifications

/// Runs for each message push before iOS shows it. One-to-one messages become communication
/// notifications, with the sender's picture; everything else is shown as it came.
final class NotificationService: UNNotificationServiceExtension {
    private static let photos: URLSession = {
        let configuration = URLSessionConfiguration.default
        // Each uploaded photo has its own address, so a saved copy is never out of date.
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 50 * 1024 * 1024)
        // iOS allows about 30 seconds in total; a message shouldn't wait that long for a picture.
        configuration.timeoutIntervalForResource = 8
        return URLSession(configuration: configuration)
    }()

    private let lock = NSLock()
    private var contentHandler: ((UNNotificationContent) -> Void)?
    /// Shown if time runs out.
    private var fallback: UNNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let content = request.content
        guard let message = DirectMessageNotification(title: content.title, userInfo: content.userInfo) else {
            contentHandler(content)
            return
        }
        let initials = message.initialsAvatar()
        lock.withLock {
            self.contentHandler = contentHandler
            fallback = Self.content(content, showing: message.intent(avatar: initials))
        }
        Task {
            let photo = await Self.photo(at: message.photoURL)
            let intent = message.intent(avatar: photo ?? initials)
            let interaction = INInteraction(intent: intent, response: nil)
            interaction.direction = .incoming
            interaction.groupIdentifier = message.chatId
            try? await interaction.donate()
            deliver(Self.content(content, showing: intent))
        }
    }

    override func serviceExtensionTimeWillExpire() {
        if let fallback = lock.withLock({ fallback }) { deliver(fallback) }
    }

    /// Hands iOS the first result; a later one is ignored.
    private func deliver(_ content: UNNotificationContent) {
        let handler = lock.withLock {
            defer { contentHandler = nil }
            return contentHandler
        }
        handler?(content)
    }

    private static func content(
        _ content: UNNotificationContent,
        showing intent: INSendMessageIntent
    ) -> UNNotificationContent {
        (try? content.updating(from: intent)) ?? content
    }

    private static func photo(at url: URL?) async -> Data? {
        guard let url,
              let (data, response) = try? await photos.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return DirectMessageNotification.thumbnail(from: data)
    }
}
