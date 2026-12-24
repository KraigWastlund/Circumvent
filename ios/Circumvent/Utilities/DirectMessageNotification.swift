import Intents
import SwiftUI
import UIKit
import UserNotifications

/// Who sent a one-to-one message, read from its push. The notification extension uses it to show
/// the sender's picture where iOS otherwise puts the app icon.
struct DirectMessageNotification: Equatable {
    let chatId: String
    let senderId: String
    let senderName: String
    var photoURL: URL?
    var colorHex: String

    /// nil for group messages, reminders and everything else that stays a normal notification.
    /// The keys are set by firebase/functions/src/push.ts.
    init?(title: String, userInfo: [AnyHashable: Any]) {
        guard userInfo["directMessage"] as? String == "true",
              let chatId = NotificationRouting.chatId(from: userInfo),
              let senderId = NotificationRouting.senderId(from: userInfo),
              !title.isEmpty
        else { return nil }
        self.chatId = chatId
        self.senderId = senderId
        senderName = title
        photoURL = (userInfo["senderPhotoURL"] as? String)
            .flatMap(URL.init(string:))
            .flatMap { $0.scheme == "https" ? $0 : nil }
        colorHex = userInfo["senderColor"] as? String ?? AvatarPalette.colors[0]
    }

    /// The message text is left out: iOS keeps donated intents, and the notification has the text.
    func intent(avatar: Data?) -> INSendMessageIntent {
        let sender = INPerson(
            personHandle: INPersonHandle(value: senderId, type: .unknown),
            nameComponents: nil,
            displayName: senderName,
            image: avatar.map(INImage.init(imageData:)),
            contactIdentifier: nil,
            customIdentifier: senderId
        )
        return INSendMessageIntent(
            recipients: nil,
            outgoingMessageType: .outgoingMessageText,
            content: nil,
            speakableGroupName: nil,
            conversationIdentifier: chatId,
            serviceName: nil,
            sender: sender,
            attachments: nil
        )
    }

    /// The colored initials the app shows for people without a photo.
    func initialsAvatar(side: CGFloat = 180) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { context in
            UIColor(AvatarPalette.color(from: colorHex)).setFill()
            context.fill(bounds)
            let text = NSAttributedString(string: AvatarPalette.initials(from: senderName), attributes: [
                .font: UIFont.systemFont(ofSize: side * 0.36, weight: .semibold),
                .foregroundColor: UIColor(AvatarPalette.initialsColor(on: colorHex))
            ])
            let size = text.size()
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        }
    }

    /// A small copy of a downloaded photo, made without decoding it at full size: iOS stops
    /// extensions that use much memory. nil when the data isn't an image.
    static func thumbnail(from data: Data, maxPixels: Int = 240) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
    }
}
