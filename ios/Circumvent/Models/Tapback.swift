import Foundation

enum Tapback: String, Codable, CaseIterable, Hashable, Sendable {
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

    static func fromWire(_ value: String) -> Tapback? {
        switch value {
        case "thumbsUp", "👍": return .thumbsUp
        case "heart", "❤️": return .heart
        case "laugh", "😂": return .laugh
        default: return Tapback(rawValue: value)
        }
    }
}
