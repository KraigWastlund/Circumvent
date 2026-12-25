import Foundation

/// Limits of a quick video message, recorded with the composer's video button.
enum VideoMessageLimits {
    /// Recording stops at this length, and the clip waits for Send or Cancel, also with a held button.
    static let maxDuration: TimeInterval = 5
    /// Shorter recordings are dropped as accidental taps.
    static let minDuration: TimeInterval = 0.5
}

/// What a held video button does as the finger slides, or time runs out.
enum VideoMessageHold {
    enum Action: Equatable {
        case keepRecording
        case cancel
        /// The hold is over, and the clip waits for Send or Cancel as if it was started with a tap.
        case askToSend
    }

    /// `offset` is how far the finger slid (negative = left).
    static func action(offset: CGFloat, cancelDistance: CGFloat, reachedLimit: Bool) -> Action {
        if offset <= -cancelDistance { return .cancel }
        return reachedLimit ? .askToSend : .keepRecording
    }
}
