import Foundation

/// Voice message limits, matching `firebase/storage.rules` and `firebase/firestore.rules`.
enum VoiceLimits {
    /// Storage cap for one `.m4a` (strictly less than this).
    static let maxBytes = 10 * 1024 * 1024
    /// Recording stops (and waits for Send or Cancel) at this length.
    static let maxDuration: TimeInterval = 10 * 60
    /// Shorter recordings are dropped as accidental taps.
    static let minDuration: TimeInterval = 0.5
    /// Bars stored with each message.
    static let waveformBars = 48
    /// Content type written to Storage and Firestore.
    static let contentType = "audio/mp4"
}

/// Waveform stored on the message as a short hex string: one character per bar, 0–f.
/// A string is easy to size-check and pattern-check in Firestore rules.
enum VoiceWaveform {
    /// Reduces raw 0...1 meter levels to `bars` values by taking the loudest sample per bucket.
    static func downsample(_ levels: [Float], to bars: Int = VoiceLimits.waveformBars) -> [Float] {
        guard bars > 0, !levels.isEmpty else { return [] }
        if levels.count <= bars { return levels.map(clamp) }
        var result: [Float] = []
        result.reserveCapacity(bars)
        for bar in 0..<bars {
            let start = bar * levels.count / bars
            let end = max(start + 1, (bar + 1) * levels.count / bars)
            result.append(clamp(levels[start..<end].max() ?? 0))
        }
        return result
    }

    static func encode(_ levels: [Float]) -> String {
        let digits = Array("0123456789abcdef")
        return String(levels.prefix(128).map { level in
            digits[Int((clamp(level) * 15).rounded())]
        })
    }

    /// nil for a missing or malformed string (the bubble then draws flat bars).
    static func decode(_ string: String?) -> [Float]? {
        guard let string, !string.isEmpty, string.count <= 128 else { return nil }
        var result: [Float] = []
        for character in string {
            guard let value = character.hexDigitValue, value < 16 else { return nil }
            result.append(Float(value) / 15)
        }
        return result
    }

    /// Meter reading in dBFS (-160...0) to a 0...1 bar height. Quiet rooms sit near 0.
    static func level(fromDecibels db: Float) -> Float {
        guard db.isFinite else { return 0 }
        let floor: Float = -50
        return clamp((max(db, floor) - floor) / -floor)
    }

    /// Fits `levels` to exactly `count` bars for drawing (stretching short lists).
    static func resample(_ levels: [Float], to count: Int) -> [Float] {
        guard count > 0 else { return [] }
        guard !levels.isEmpty else { return Array(repeating: 0, count: count) }
        if levels.count == count { return levels }
        return (0..<count).map { index in
            let position = Double(index) * Double(levels.count) / Double(count)
            return levels[min(levels.count - 1, Int(position))]
        }
    }

    private static func clamp(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}
