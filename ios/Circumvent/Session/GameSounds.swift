import AVFoundation
import Observation
import os

@MainActor
protocol GameSoundPlaying: AnyObject {
    /// Gets everything ready, so the first sound isn't late.
    func prepare()
    func play(_ sound: GameSound)
    /// Ends what is heard.
    func stop()
}

/// Plays the sounds of a live game, unless this person turned them off.
@MainActor
@Observable
final class GameSounds {
    /// The same for every live game, and kept on this device.
    static let storageKey = "games.sounds"
    /// How long a bang is heard before the winner's fanfare.
    nonisolated static let afterBoom = Duration.milliseconds(800)

    private(set) var isOn: Bool
    @ObservationIgnored private let player: GameSoundPlaying
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let gap: Duration
    @ObservationIgnored private var later: Task<Void, Never>?

    init(player: GameSoundPlaying? = nil, defaults: UserDefaults = .standard, gap: Duration = GameSounds.afterBoom) {
        self.player = player ?? GameSoundPlayer()
        self.defaults = defaults
        self.gap = gap
        isOn = defaults.object(forKey: Self.storageKey) as? Bool ?? true
    }

    func prepare() {
        if isOn { player.prepare() }
    }

    func toggle() {
        isOn.toggle()
        defaults.set(isOn, forKey: Self.storageKey)
        if isOn { player.prepare() } else { stop() }
    }

    func play(_ sound: GameSound) {
        if isOn { player.play(sound) }
    }

    /// The first at once and each other one a moment after the one before it.
    func play(_ sounds: [GameSound]) {
        guard let first = sounds.first else { return }
        play(first)
        let rest = sounds.dropFirst()
        guard !rest.isEmpty else { return }
        later?.cancel()
        later = Task {
            for sound in rest {
                try? await Task.sleep(for: gap)
                if Task.isCancelled { return }
                play(sound)
            }
        }
    }

    func stop() {
        later?.cancel()
        later = nil
        player.stop()
    }

    /// While a voice chat runs, the sounds play along with it and leave the device's audio as it is:
    /// changing it would silence everyone. Returns once no sound is about to change it.
    static func shareAudio(_ isShared: Bool) async { await GameSoundPlayer.shareAudio(isShared) }
}

/// Keeps every sound ready in a player of its own, so it plays at once and over the others.
/// A device that can't play them has a game without sounds.
private final class GameSoundPlayer: GameSoundPlaying {
    private let tracks = Tracks()

    /// A voice message goes on while a game is open. The silent switch doesn't count for it, so the
    /// sounds would be heard with it on, and changing that would silence the message.
    private var isAudioTaken: Bool { VoicePlayer.shared.isPlaying || VoicePlayer.shared.isRecording }

    nonisolated init() {}

    func prepare() {
        if !isAudioTaken { tracks.prepare() }
    }

    func play(_ sound: GameSound) {
        if !isAudioTaken { tracks.play(sound) }
    }

    func stop() { tracks.stop() }

    static func shareAudio(_ isShared: Bool) async {
        await withCheckedContinuation { continuation in
            Tracks.queue.async {
                Tracks.isShared = isShared
                continuation.resume()
            }
        }
    }

    /// Away from the main thread, where starting a sound could hold up a frame.
    private final class Tracks: @unchecked Sendable {
        private static let log = Logger(subsystem: "com.ktw.circumvent", category: "GameSounds")

        /// The same for every game, so a voice chat can wait for it.
        static let queue = DispatchQueue(label: "com.ktw.circumvent.game-sounds", qos: .userInteractive)
        /// Only on `queue`.
        nonisolated(unsafe) static var isShared = false
        private var queue: DispatchQueue { Self.queue }
        /// Only on `queue`.
        private var players: [GameSound: AVAudioPlayer] = [:]

        func prepare() {
            queue.async { [self] in
                attempt {
                    try useAmbientAudio()
                    for sound in GameSound.allCases { try player(sound).prepareToPlay() }
                }
            }
        }

        func play(_ sound: GameSound) {
            queue.async { [self] in
                attempt {
                    try useAmbientAudio()
                    let player = try player(sound)
                    player.currentTime = 0
                    // Such as during a call, or after the system's audio started over. The next time
                    // begins with a new one.
                    if !player.play() { players[sound] = nil }
                }
            }
        }

        func stop() {
            queue.async { [self] in
                players.values.forEach { $0.stop() }
                players = [:]
            }
        }

        /// Follows the silent switch and leaves other apps' music alone. Voice messages and videos
        /// set what they need when they play.
        private func useAmbientAudio() throws {
            guard !Self.isShared else { return }
            let session = AVAudioSession.sharedInstance()
            if session.category != .ambient { try session.setCategory(.ambient) }
        }

        private func player(_ sound: GameSound) throws -> AVAudioPlayer {
            if let player = players[sound] { return player }
            let file = GameTones.file(GameTones.render(sound))
            let player = try AVAudioPlayer(data: file, fileTypeHint: AVFileType.wav.rawValue)
            players[sound] = player
            return player
        }

        private func attempt(_ work: () throws -> Void) {
            do { try work() } catch { Self.log.error("No sound: \(error.localizedDescription)") }
        }
    }
}

// MARK: - When to play what

/// Keep the same as `LiveGameSounds.kt` on Android.
enum LiveGameSounds {
    /// Quick Draw counts down this many seconds.
    static let lastSeconds = 5

    /// What someone hears when a game of Word Bomb goes from `before` to `after`.
    static func ofBomb(from before: BombState?, to after: BombState?) -> [GameSound] {
        // Someone who has just opened the game doesn't hear what happened earlier.
        guard let before, let after, after.turn != before.turn else { return [] }
        var sounds: [GameSound] = []
        switch after.last {
        case .boom: sounds.append(.boom)
        case .found: sounds.append(.pass)
        case nil: if after.round != before.round { sounds.append(.roundStart) }
        }
        if after.current == nil, after.winner != nil { sounds.append(.win) }
        return sounds
    }

    /// From one tick of the fuse to the next, in milliseconds: faster and faster.
    static func tickEvery(left: Int) -> Int { min(110 + left / 9, 1_000) }

    static func tick(_ turn: BombTurn, left: Int) -> GameSound {
        Double(left) < Double(turn.endsAt - turn.startsAt) * WordBomb.hurryShare ? .hurryTick : .tick
    }

    /// Ticks from when the fuse is lit until it has burned down, or until the task is cancelled.
    /// Then it is quiet until the bang.
    @MainActor
    static func burn(_ turn: BombTurn, now: () -> Int, sound: (GameSound) -> Void) async {
        while !Task.isCancelled {
            let time = now()
            guard time < turn.endsAt else { return }
            var wait = turn.startsAt - time
            if wait <= 0 {
                let left = turn.endsAt - time
                sound(tick(turn, left: left))
                wait = tickEvery(left: left)
            }
            // Looks at the time again soon, because the first reply can correct it.
            try? await Task.sleep(for: .milliseconds(min(wait, 1_000)))
        }
    }

    /// What someone hears when a game of Quick Draw goes from `before` to `after`.
    static func ofDrawing(from before: TriviaGame?, to after: TriviaGame?) -> GameSound? {
        guard let before, let after, let was = before.live, let live = after.live, !before.isFinished else { return nil }
        if after.isFinished {
            return QuickDraw.winners(playedIds: after.playedIds, scores: live.scores).isEmpty ? nil : .win
        }
        guard was.phase != live.phase || was.round != live.round else { return nil }
        switch live.phase {
        case .drawing: return .roundStart
        case .reveal: return live.winnerId == nil ? nil : .correct
        case .waiting: return nil
        }
    }

    /// The last seconds of a drawing.
    static func ofSeconds(_ seconds: Int, in game: TriviaGame?) -> GameSound? {
        guard let game, !game.isFinished, game.live?.phase == .drawing else { return nil }
        return (1...lastSeconds).contains(seconds) ? .tick : nil
    }
}
