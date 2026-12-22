import Foundation

enum MessageType: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case video
}
