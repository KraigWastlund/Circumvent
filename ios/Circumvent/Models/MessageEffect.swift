import Foundation

/// An effect that plays with a text message, such as confetti over the chat. Picked in Format
/// Text or by holding Send, and saved on the message next to its plain `text`, which is what
/// previews, notifications, search and older app versions show.
///
/// Raw values are stored in Firestore and shared with Android; `isValidCelebration` in
/// `firebase/firestore.rules` lists the same ones.
enum MessageEffect: String, Codable, CaseIterable, Hashable, Sendable {
    case confetti, balloons, fireworks, boom
    case hearts, kiss
    case lasers, disco
    case shout, slam
    case snow, stars
    case spotlight, invisibleInk

    /// The message's field in Firestore.
    static let field = "celebration"

    /// Shown in place of an Invisible Ink message's words until it is tapped.
    static let hiddenLabel = "Message in invisible ink"

    /// Nil when there is none, or one that this version doesn't know.
    init?(wire: Any?) {
        guard let name = wire as? String else { return nil }
        self.init(rawValue: name)
    }

    enum Group: String, CaseIterable, Sendable {
        case celebration, love, party, loud, cozy, surprise

        var title: String { rawValue.capitalized }

        var effects: [MessageEffect] {
            switch self {
            case .celebration: return [.confetti, .balloons, .fireworks, .boom]
            case .love: return [.hearts, .kiss]
            case .party: return [.lasers, .disco]
            case .loud: return [.shout, .slam]
            case .cozy: return [.snow, .stars]
            case .surprise: return [.spotlight, .invisibleInk]
            }
        }
    }

    var title: String {
        self == .invisibleInk ? "Invisible Ink" : rawValue.capitalized
    }

    var emoji: String {
        switch self {
        case .confetti: return "🎉"
        case .balloons: return "🎈"
        case .fireworks: return "🎆"
        case .boom: return "💥"
        case .hearts: return "❤️"
        case .kiss: return "💋"
        case .lasers: return "⚡️"
        case .disco: return "🪩"
        case .shout: return "📣"
        case .slam: return "🔨"
        case .snow: return "❄️"
        case .stars: return "✨"
        case .spotlight: return "🔦"
        case .invisibleInk: return "🫥"
        }
    }

    /// Seconds it plays. Invisible Ink doesn't play: it hides the message until it is tapped.
    var duration: Double {
        switch self {
        case .confetti, .fireworks, .disco, .stars, .spotlight: return 3.5
        case .balloons, .hearts, .kiss: return 4
        case .lasers: return 3
        case .snow: return 5
        case .boom, .shout: return 1.4
        case .slam: return 0.8
        case .invisibleInk: return 0
        }
    }

    /// What VoiceOver says after a message that has it.
    var spokenHint: String {
        "Has \(title) effect, double tap to \(self == .invisibleInk ? "show or hide the message" : "play")"
    }

    /// Moves the message itself instead of playing over the chat.
    var movesMessage: Bool { self == .shout || self == .slam }

    /// Gives the whole chat a shake.
    var shakesChat: Bool { self == .boom || self == .slam }

    /// Has quickly changing light, which the Dim Flashing Lights setting asks to leave out.
    var flashes: Bool { self == .boom || self == .fireworks || self == .lasers || self == .disco }
}
