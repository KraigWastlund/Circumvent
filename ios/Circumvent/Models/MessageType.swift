import Foundation

enum MessageType: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case video
    /// Voice message: `.m4a` in Storage plus duration and waveform on the message.
    case audio
    /// "Kraig added Logan". Written only by the `onChatMemberAdded` Cloud Function;
    /// the rules reject it from clients.
    case memberAdded

    /// A centered line about the chat itself, not something a person sent.
    var isSystem: Bool { self == .memberAdded }
}
