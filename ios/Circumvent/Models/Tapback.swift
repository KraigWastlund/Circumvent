import Foundation

enum Tapback: String, Codable, CaseIterable, Sendable {
    case thumbsUp
    case heart
    case laugh

    var emoji: String {
        switch self {
        case .thumbsUp: return "👍"
        case .heart: return "❤️"
        case .laugh: return "😂"
        }
    }
}
