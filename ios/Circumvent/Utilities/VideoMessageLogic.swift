import Foundation

/// Limits of a quick video message, recorded with the composer's video button.
enum VideoMessageLimits {
    /// Recording stops at this length. A held button then sends the clip; otherwise it waits for Send.
    static let maxDuration: TimeInterval = 5
    /// Shorter recordings are dropped as accidental taps.
    static let minDuration: TimeInterval = 0.5
}

/// What a held video button does as the finger slides, is lifted, or time runs out.
enum VideoMessageHold {
    enum Action: Equatable {
        case keepRecording
        case cancel
        case send
    }

    /// Sliding left further than this looks like the start of a cancel, so a clip that reaches
    /// its full length then isn't sent until the finger goes back or is lifted.
    static let cancelIntent: CGFloat = 24

    /// `offset` is how far the finger slid (negative = left).
    static func action(offset: CGFloat, cancelDistance: CGFloat, reachedLimit: Bool) -> Action {
        if offset <= -cancelDistance { return .cancel }
        return reachedLimit && offset > -cancelIntent ? .send : .keepRecording
    }
}
