import CoreGraphics

/// The one button that replaces the mic and video buttons with `ComposerRecordLayout.fourButtons`:
/// it opens into the microphone and the camera above it. Either a tap opens it and another tap
/// chooses, or in Live Mode the finger stays down, slides onto one, and lifts to send.
struct RecordPicker: Equatable {
    enum Choice: CaseIterable {
        /// From left to right.
        case voice, video
    }

    enum Phase {
        case closed
        /// Opened by a tap, and waits for another one.
        case open
        /// The finger is down and hasn't chosen yet.
        case held
        /// The finger is down and chose `choice`.
        case chosen
    }

    static let choiceSize: CGFloat = 52
    /// Between the button and the two above it.
    static let gap: CGFloat = 12
    /// How long the finger rests on one of the two to choose it, so that one can be crossed to
    /// reach the other.
    static let restTime: Duration = .milliseconds(120)

    private(set) var phase: Phase = .closed
    /// What the finger is on, or chose.
    private(set) var choice: Choice?
    /// How far the finger slid since it chose (negative = left).
    private(set) var slide: CGFloat = 0
    private var fingerX: CGFloat = 0
    private var chosenX: CGFloat = 0

    /// Changes whenever the finger has to rest anew.
    var resting: Choice? { phase == .held ? choice : nil }

    /// The button was tapped.
    mutating func open() {
        self = RecordPicker()
        phase = .open
    }

    mutating func close() { self = RecordPicker() }

    mutating func press() {
        self = RecordPicker()
        phase = .held
    }

    /// Where the finger is: `x` from the button's middle, and `above` its top edge.
    mutating func move(x: CGFloat, above: CGFloat) {
        fingerX = x
        switch phase {
        case .held: choice = Self.choice(x: x, above: above)
        case .chosen: slide = x - chosenX
        case .closed, .open: break
        }
    }

    /// The finger rested on `choice`. Returns what to record, if anything.
    mutating func choose() -> Choice? {
        guard let choice = resting else { return nil }
        phase = .chosen
        chosenX = fingerX
        return choice
    }

    /// More than what is drawn, as the finger covers it.
    static func choice(x: CGFloat, above: CGFloat) -> Choice? {
        guard above >= gap / 2, above <= gap + choiceSize * 1.5, abs(x) <= choiceSize * 1.3 else { return nil }
        return x < 0 ? .voice : .video
    }
}
