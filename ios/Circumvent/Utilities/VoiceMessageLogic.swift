import Foundation
import SwiftUI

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

/// Which plays the sender still has to be told about: each voice message once per person, and
/// again only when saving it failed.
struct VoicePlayReports {
    private struct Key: Hashable {
        var messageId: String
        var uid: String
    }

    private var reported: Set<Key> = []

    /// Whether to save that `uid` plays `message` now. The rules refuse a second time.
    mutating func shouldReport(_ message: Message, uid: String) -> Bool {
        guard message.isVoice, !uid.isEmpty, message.senderId != uid, message.playedAt[uid] == nil else { return false }
        return reported.insert(Key(messageId: message.id, uid: uid)).inserted
    }

    /// Saving failed, so the next play counts again.
    mutating func failed(_ message: Message, uid: String) {
        reported.remove(Key(messageId: message.id, uid: uid))
    }
}

/// Which voice messages are unplayed, and which new arrivals auto-play in Live Mode.
enum VoiceQueue {
    /// A voice message the current user has not played yet (their own never count).
    static func isUnplayed(_ message: Message, currentUid: String, playedIds: Set<String>) -> Bool {
        message.isVoice && message.senderId != currentUid && !playedIds.contains(message.id)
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
/// Live Mode auto-play). Capped so it never grows without bound.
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
