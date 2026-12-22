import Foundation

enum MessageType: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case video
    /// Voice message: `.m4a` in Storage plus duration and waveform on the message.
    case audio
}
