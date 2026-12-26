import FirebaseFirestore
import Foundation

/// Voice chat in a live game: everyone's app talks to every other one directly, with WebRTC. Firestore
/// only helps them find each other. The same on Android; `firestore.rules` describes both collections.
enum GameVoice {
    /// More would be too much for a phone that sends its sound to each of the others.
    static let maxPeople = 6
    /// Someone whose app hasn't said anything for this long, in milliseconds, is no longer there.
    static let staleAfter = 60_000
    /// These only tell a device its own address on the internet. No sound goes through them.
    static let stunServers = ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]

    /// Everyone who is there, first come, first served. The clocks of the devices don't matter.
    static func present(_ members: [VoiceMember]) -> [VoiceMember] {
        let newest = members.compactMap(\.at).max() ?? 0
        return members
            .filter { ($0.at ?? .max) >= newest - staleAfter }
            .sorted { first, second in
                let (a, b) = (first.joinedAt ?? .max, second.joinedAt ?? .max)
                return a == b ? isEarlier(first.uid, second.uid) : a < b
            }
    }

    /// Of two people, the one who offers the connection. The other only answers.
    static func offers(_ uid: String, to other: String) -> Bool { isEarlier(uid, other) }

    private static func isEarlier(_ first: String, _ second: String) -> Bool {
        first.utf8.lexicographicallyPrecedes(second.utf8)
    }

    /// Nobody can talk while someone draws, or they could give the word away.
    static func isOpen(_ game: TriviaGame?) -> Bool {
        guard let game, let live = game.live else { return false }
        return game.isFinished || live.phase != .drawing
    }

    /// Tells one connection of someone's app from the next.
    static func fingerprint(of sdp: String) -> String? {
        sdp.split(whereSeparator: \.isNewline).first { $0.hasPrefix("a=fingerprint:") }.map(String.init)
    }
}

/// Someone in the voice chat: a document in `voice`, named after them.
struct VoiceMember: Equatable, Sendable {
    var uid: String
    /// A new one each time they join.
    var session: String
    /// In milliseconds, as is the next one. Nil until the server's time is known.
    var joinedAt: Int?
    var at: Int?
    var isMuted = false
}

extension VoiceMember {
    init?(uid: String, data: [String: Any]) {
        guard let session = data["session"] as? String else { return nil }
        self.init(
            uid: uid, session: session, joinedAt: milliseconds(data["joinedAt"]), at: milliseconds(data["at"]),
            isMuted: data["muted"] as? Bool ?? false
        )
    }
}

private func milliseconds(_ value: Any?) -> Int? {
    guard let date = (value as? Timestamp)?.dateValue() ?? value as? Date else { return nil }
    return Int((date.timeIntervalSince1970 * 1_000).rounded())
}

/// A way to reach a device.
struct VoiceCandidate: Equatable, Sendable {
    var candidate: String
    var sdpMid: String
    var sdpMLineIndex: Int
}

/// What one app tells another to get connected: a document in `voiceSignals`.
struct VoiceSignal: Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case offer(String)
        case answer(String)
        case candidate(VoiceCandidate)
    }

    var from: String
    var to: String
    var fromSession: String
    var toSession: String
    var content: Content

    /// Without `createdAt`, which the server sets.
    var data: [String: Any] {
        var data: [String: Any] = ["from": from, "to": to, "fromSession": fromSession, "toSession": toSession]
        switch content {
        case .offer(let sdp):
            data["kind"] = "offer"
            data["sdp"] = sdp
        case .answer(let sdp):
            data["kind"] = "answer"
            data["sdp"] = sdp
        case .candidate(let candidate):
            data["kind"] = "candidate"
            data["candidate"] = candidate.candidate
            data["sdpMid"] = candidate.sdpMid
            data["sdpMLineIndex"] = candidate.sdpMLineIndex
        }
        return data
    }
}

extension VoiceSignal {
    init?(data: [String: Any]) {
        guard let from = data["from"] as? String, let to = data["to"] as? String,
              let fromSession = data["fromSession"] as? String, let toSession = data["toSession"] as? String else { return nil }
        let content: Content
        switch (data["kind"] as? String, data["sdp"] as? String) {
        case ("offer", let sdp?): content = .offer(sdp)
        case ("answer", let sdp?): content = .answer(sdp)
        case ("candidate", _):
            guard let candidate = data["candidate"] as? String, let mid = data["sdpMid"] as? String,
                  let line = data["sdpMLineIndex"] as? Int else { return nil }
            content = .candidate(VoiceCandidate(candidate: candidate, sdpMid: mid, sdpMLineIndex: line))
        default: return nil
        }
        self.init(from: from, to: to, fromSession: fromSession, toSession: toSession, content: content)
    }
}

/// `GameRepository` in the app. The writes don't wait: without a connection they go out later.
protocol VoiceSignaling: Sendable {
    /// Everyone's documents. Ends when they can't be read, as do the signals.
    func voiceMembers(chatId: String, gameId: String) -> AsyncStream<[VoiceMember]>
    /// What others tell `uid`, oldest first and each once. It is deleted as it is read.
    func voiceSignals(chatId: String, gameId: String, to uid: String) -> AsyncStream<[VoiceSignal]>
    func joinVoice(chatId: String, gameId: String, uid: String, session: String, isMuted: Bool)
    /// Says that they are still there.
    func stayInVoice(chatId: String, gameId: String, uid: String, isMuted: Bool)
    /// `done` is called once the server knows.
    func leaveVoice(chatId: String, gameId: String, uid: String, done: @escaping @MainActor @Sendable () -> Void)
    func sendVoiceSignal(chatId: String, gameId: String, signal: VoiceSignal)
}
