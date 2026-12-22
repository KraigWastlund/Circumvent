import Foundation

struct ReadReceipt: Codable, Equatable, Hashable, Sendable {
    var userId: String
    var readAt: Date
}
