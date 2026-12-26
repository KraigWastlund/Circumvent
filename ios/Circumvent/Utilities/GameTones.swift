import Foundation

/// The sounds of live games. `GameTones` works each of them out, so the app carries no sound files.
/// Keep them the same as in `GameTones.kt` on Android.
enum GameSound: CaseIterable, Sendable {
    /// The fuse, or the last seconds.
    case tick
    /// The same once it gets close.
    case hurryTick
    /// A word was good, so the bomb moves on.
    case pass
    /// A word wasn't good.
    case reject
    case boom
    case roundStart
    /// Someone guessed the drawing.
    case correct
    /// Someone won a round of Word Bomb, or a game.
    case win

    var seconds: Double {
        switch self {
        case .tick, .hurryTick: return 0.05
        case .pass: return 0.22
        case .reject: return 0.26
        case .roundStart: return 0.5
        case .correct: return 0.7
        case .boom, .win: return 1.5
        }
    }

    /// The highest peak, of 1. What is heard often is quieter.
    var loudness: Double {
        switch self {
        case .tick: return 0.4
        case .reject: return 0.45
        case .hurryTick, .roundStart: return 0.55
        case .pass, .correct: return 0.6
        case .win: return 0.7
        case .boom: return 0.95
        }
    }
}

/// Makes the sounds of `GameSound` as 16-bit samples on one channel.
enum GameTones {
    static let sampleRate = 48_000

    static func render(_ sound: GameSound) -> [Int16] {
        var wave = Wave(seconds: sound.seconds)
        switch sound {
        case .tick: wave.click(1_500)
        case .hurryTick: wave.click(2_300)
        case .pass:
            wave.chime(0, d5, decay: 0.05)
            wave.chime(0.07, a5, decay: 0.05)
        case .reject:
            wave.buzz(0, length: 0.09, 175)
            wave.buzz(0.12, length: 0.13, 140)
        case .boom: wave.explosion()
        case .roundStart:
            wave.chime(0, g4, decay: 0.1)
            wave.chime(0.12, d5, decay: 0.13)
        case .correct:
            wave.chime(0, c5, decay: 0.12)
            wave.chime(0.08, e5, decay: 0.12)
            wave.chime(0.16, g5, decay: 0.17)
        case .win:
            for (index, note) in [c5, e5, g5].enumerated() { wave.chime(Double(index) * 0.12, note, decay: 0.12) }
            for note in [c5, e5, g5, c6] { wave.chime(0.42, note, decay: 0.32) }
        }
        return wave.samples(loudness: sound.loudness)
    }

    /// The samples as a WAV file, which `AVAudioPlayer` takes from memory.
    static func file(_ samples: [Int16]) -> Data {
        let size = samples.count * 2
        var data = Data(capacity: 44 + size)
        func add<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        add(UInt32(36 + size))
        data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16))
        // Plain samples, one channel.
        add(UInt16(1))
        add(UInt16(1))
        add(UInt32(sampleRate))
        add(UInt32(sampleRate * 2))
        add(UInt16(2))
        add(UInt16(16))
        data.append(contentsOf: "data".utf8)
        add(UInt32(size))
        samples.forEach { add($0) }
        return data
    }

    private static let g4 = 392.0
    private static let c5 = 523.25
    private static let d5 = 587.33
    private static let e5 = 659.26
    private static let g5 = 783.99
    private static let a5 = 880.0
    private static let c6 = 1_046.5
}

private struct Wave {
    private var values: [Double]

    init(seconds: Double) {
        values = Array(repeating: 0, count: Int((seconds * Double(GameTones.sampleRate)).rounded()))
    }

    /// Adds `value` from `start` on, by the seconds since then.
    private mutating func add(_ start: Double, _ value: (Double) -> Double) {
        let rate = Double(GameTones.sampleRate)
        let first = Int(start * rate)
        for index in first..<values.count { values[index] += value(Double(index - first) / rate) }
    }

    private static func turn(_ frequency: Double, _ time: Double) -> Double { sin(2 * .pi * frequency * time) }

    /// From 0 to 1 in `length` seconds, so nothing begins or ends with a crackle.
    private static func attack(_ time: Double, _ length: Double) -> Double { pow(min(1, time / length), 2) }

    /// Knocks on wood.
    mutating func click(_ pitch: Double) {
        add(0) { time in
            Self.attack(time, 0.001) * exp(-time / 0.007)
                * (Self.turn(pitch, time) + 0.4 * Self.turn(pitch * 2.7, time))
        }
    }

    /// A small bell. Its high tones fade first.
    mutating func chime(_ start: Double, _ pitch: Double, decay: Double) {
        add(start) { time in
            let low = exp(-time / decay) * Self.turn(pitch, time)
            let middle = 0.35 * exp(-time / (decay * 0.6)) * Self.turn(pitch * 2, time)
            let high = 0.12 * exp(-time / (decay * 0.3)) * Self.turn(pitch * 3, time)
            return Self.attack(time, 0.004) * (low + middle + high)
        }
    }

    /// With overtones, because a phone's speaker can't play anything this low.
    mutating func buzz(_ start: Double, length: Double, _ pitch: Double) {
        add(start) { time in
            guard time < length else { return 0 }
            return Self.attack(time, 0.004) * Self.attack(length - time, 0.03) * tanh(3 * Self.turn(pitch, time))
        }
    }

    /// Noise that gets duller while it fades, over a falling thump. The same every time.
    mutating func explosion() {
        let rate = Double(GameTones.sampleRate)
        var seed: UInt32 = 7
        var once = 0.0
        var twice = 0.0
        var phase = 0.0
        add(0) { time in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Double(seed) / Double(UInt32.max) * 2 - 1
            let cutoff = 250 + 5_000 * exp(-time / 0.14)
            let share = 1 - exp(-2 * .pi * cutoff / rate)
            once += share * (noise - once)
            twice += share * (once - twice)
            phase += (45 + 130 * exp(-time / 0.09)) / rate
            let thump = sin(2 * .pi * phase) * exp(-time / 0.3)
            // Pushed past its limit, which also makes the thump heard on small speakers.
            return Self.attack(time, 0.002) * tanh(2.5 * (thump + 2.2 * twice * exp(-time / 0.4)))
        }
    }

    func samples(loudness: Double) -> [Int16] {
        let fade = Double(GameTones.sampleRate) / 100
        let peak = values.map(abs).max() ?? 1
        return values.enumerated().map { index, value in
            let end = min(1, Double(values.count - 1 - index) / fade)
            return Int16(value / peak * loudness * end * Double(Int16.max))
        }
    }
}
