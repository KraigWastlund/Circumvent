import Foundation
import SwiftUI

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

/// Playback speed toggle: 1x → 1.5x → 2x → 1x.
enum VoicePlaybackRate: Float, CaseIterable {
    case normal = 1
    case fast = 1.5
    case fastest = 2

    var next: VoicePlaybackRate {
        switch self {
        case .normal: return .fast
        case .fast: return .fastest
        case .fastest: return .normal
        }
    }

    var label: String {
        switch self {
        case .normal: return "1x"
        case .fast: return "1.5x"
        case .fastest: return "2x"
        }
    }
}

/// How the mic button records. Set by Live Mode.
enum VoiceRecordingMode: String {
    /// Tap the mic to start, tap Send to send.
    case tapToggle
    /// Press and hold the mic, release to send, slide left to cancel.
    case holdToRecord
}

/// Keys for the device-only voice settings.
enum VoiceSettings {
    static let recordingModeKey = "voice.recordingMode"
    static let autoPlayInChatKey = "voice.autoPlayInOpenChat"
    static let playbackRateKey = "voice.playbackRate"
}

/// Live Mode: hold to record plus automatic playback in the open chat. Stored in the two
/// settings it replaced, so it is on only when both are on, and setting it writes both.
/// Someone who had just one of them on gets Live Mode off, and neither behavior.
@propertyWrapper
struct LiveModeStorage: DynamicProperty {
    @AppStorage private var recordingMode: VoiceRecordingMode
    @AppStorage private var autoPlay: Bool

    init(store: UserDefaults? = nil) {
        _recordingMode = AppStorage(wrappedValue: .tapToggle, VoiceSettings.recordingModeKey, store: store)
        _autoPlay = AppStorage(wrappedValue: false, VoiceSettings.autoPlayInChatKey, store: store)
    }

    var wrappedValue: Bool {
        get { recordingMode == .holdToRecord && autoPlay }
        nonmutating set {
            recordingMode = newValue ? .holdToRecord : .tapToggle
            autoPlay = newValue
        }
    }

    var projectedValue: Binding<Bool> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

/// Which voice message plays next, and which new arrivals auto-play.
enum VoiceQueue {
    /// A voice message the current user has not played yet (their own never count).
    static func isUnplayed(_ message: Message, currentUid: String, playedIds: Set<String>) -> Bool {
        message.isVoice && message.senderId != currentUid && !playedIds.contains(message.id)
    }

    /// The first unplayed voice message after `finishedId` in thread order.
    static func nextUnplayed(
        after finishedId: String,
        in messages: [Message],
        currentUid: String,
        playedIds: Set<String>
    ) -> Message? {
        guard let index = messages.firstIndex(where: { $0.id == finishedId }) else { return nil }
        return messages[(index + 1)...].first {
            isUnplayed($0, currentUid: currentUid, playedIds: playedIds)
        }
    }

    /// Incoming, unplayed voice messages that appeared in this snapshot and were sent
    /// after the chat was opened (so history loading in does not start playing).
    static func newArrivals(
        old: [Message],
        new: [Message],
        openedAt: Date,
        currentUid: String,
        playedIds: Set<String>,
        slack: TimeInterval = 10
    ) -> [Message] {
        let known = Set(old.map(\.id))
        return new.filter { message in
            !known.contains(message.id)
                && message.createdAt >= openedAt.addingTimeInterval(-slack)
                && isUnplayed(message, currentUid: currentUid, playedIds: playedIds)
        }
    }
}

/// Voice messages this user has played on this device (drives the unplayed dot and
/// auto-play next). Capped so it never grows without bound.
enum VoicePlayedStore {
    static let limit = 1000

    static func key(uid: String) -> String { "voice.played.\(uid)" }

    static func load(uid: String, defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: key(uid: uid)) ?? []
    }

    static func save(_ ids: [String], uid: String, defaults: UserDefaults = .standard) {
        defaults.set(Array(ids.suffix(limit)), forKey: key(uid: uid))
    }
}
