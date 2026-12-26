import Foundation
import Observation
import UIKit

/// Plays message effects in one chat: each once when its message first shows up on screen, and
/// again when the message is tapped.
///
/// Only messages sent after the user last read the chat play by themselves, so opening a chat or
/// scrolling through it doesn't replay old ones. Several new ones play one after another.
@MainActor
@Observable
final class MessageEffectPlayer {
    struct Playback: Equatable {
        /// Different each time.
        let id: Int
        let messageId: String
        let effect: MessageEffect
        let startedAt: Date
    }

    /// More than this many new effects on screen together: only the newest play.
    static let maxInARow = 3

    private(set) var current: Playback?
    /// Changes for a message each time Shout or Slam plays on it.
    private(set) var bubblePlays: [String: Int] = [:]
    /// Changes each time the chat is to shake.
    private(set) var shakes = 0
    /// Invisible Ink messages that were tapped. They are hidden again the next time the chat opens.
    private(set) var revealedIds: Set<String> = []
    /// Where messages with Spotlight are, in global coordinates.
    var litFrames: [String: CGRect] = [:]

    private struct Shown {
        var senderId: String?
        var effect: MessageEffect
        var createdAt: Date
    }

    @ObservationIgnored private var shown: [String: Shown] = [:]
    @ObservationIgnored private var playedIds: Set<String> = []
    /// Messages up to here were read before the chat was opened. Nothing plays until it is known.
    @ObservationIgnored private var readAt: Date?
    @ObservationIgnored private var openedAt: Date?
    @ObservationIgnored private var currentUid: String?
    @ObservationIgnored private var lastPlayId = 0
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?

    /// The app isn't on screen: new effects wait.
    @ObservationIgnored var isPaused = false {
        didSet { if !isPaused { playNext() } }
    }

    /// The chat was opened. Later calls change nothing: what arrives while it is open is new.
    /// - Parameter readAt: When the user last read this chat before; nil if they never did.
    func opened(readAt: Date?, currentUid: String? = nil, now: Date = Date()) {
        guard self.readAt == nil else { return }
        openedAt = now
        self.currentUid = currentUid
        for (id, message) in shown { skipIfOwnAndOld(id, message) }
        self.readAt = readAt ?? .distantPast
        playNext()
    }

    func messageShown(_ id: String, effect: MessageEffect, createdAt: Date, senderId: String? = nil) {
        let message = Shown(senderId: senderId, effect: effect, createdAt: createdAt)
        // Only when it comes on screen: the server's time for one just sent can be a little earlier.
        if shown[id] == nil { skipIfOwnAndOld(id, message) }
        shown[id] = message
        playNext()
    }

    /// What the user sent on an earlier visit played then. `readAt` doesn't tell: sending doesn't
    /// mark the chat read.
    private func skipIfOwnAndOld(_ id: String, _ message: Shown) {
        guard let openedAt, let currentUid, message.senderId == currentUid, message.createdAt <= openedAt else { return }
        playedIds.insert(id)
    }

    func messageHidden(_ id: String) {
        shown[id] = nil
    }

    /// Lets a sheet close first, so it doesn't cover the effect of what was sent from it.
    func hold(for duration: Duration = .milliseconds(600)) {
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            self.holdTask = nil
            self.playNext()
        }
    }

    /// Plays again. A tap during Spotlight ends it; one on Invisible Ink shows or hides the message.
    func tapped(_ id: String, effect: MessageEffect) {
        if effect == .invisibleInk {
            revealTask?.cancel()
            if revealedIds.remove(id) == nil { revealedIds.insert(id) }
        } else if effect == .spotlight, current?.messageId == id {
            finish()
        } else {
            play(id, effect: effect)
        }
    }

    /// Shows what an effect looks like. Invisible Ink clears by itself after a moment.
    func preview(_ id: String, effect: MessageEffect?) {
        stop()
        revealedIds.remove(id)
        guard let effect else { return }
        guard effect == .invisibleInk else { return play(id, effect: effect) }
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.revealedIds.insert(id) }
        }
    }

    func stop() {
        finishTask?.cancel()
        revealTask?.cancel()
        current = nil
    }

    func isHidden(_ message: Message) -> Bool {
        message.effect == .invisibleInk && !revealedIds.contains(message.id)
    }

    private func playNext() {
        guard current == nil, !isPaused, holdTask == nil, let readAt else { return }
        let new = shown
            .filter { $0.value.effect != .invisibleInk && $0.value.createdAt > readAt && !playedIds.contains($0.key) }
            .sorted { $0.value.createdAt < $1.value.createdAt }
        playedIds.formUnion(new.dropLast(Self.maxInARow).map(\.key))
        guard let next = new.suffix(Self.maxInARow).first else { return }
        play(next.key, effect: next.value.effect)
    }

    private func play(_ id: String, effect: MessageEffect) {
        playedIds.insert(id)
        lastPlayId += 1
        current = Playback(id: lastPlayId, messageId: id, effect: effect, startedAt: Date())
        if effect.movesMessage { bubblePlays[id] = lastPlayId }
        if effect.shakesChat {
            shakes += 1
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
        finishTask?.cancel()
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(effect.duration))
            if !Task.isCancelled { self?.finish() }
        }
    }

    private func finish() {
        finishTask?.cancel()
        current = nil
        playNext()
    }
}
