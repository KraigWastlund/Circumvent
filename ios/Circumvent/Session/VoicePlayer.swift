import AVFoundation
import Foundation
import Observation
import UIKit

/// Local copies of voice messages (downloaded, or our own recordings after they send),
/// keyed by chat and message id so a tombstone can remove the file without the path.
enum VoiceAudioCache {
    static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("VoiceMessages", isDirectory: true)
    }

    static func fileURL(chatId: String, messageId: String) -> URL {
        let safe = "\(chatId)_\(messageId)".unicodeScalars.map { scalar -> String in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
                ? String(scalar) : "-"
        }.joined()
        return directory.appendingPathComponent(safe).appendingPathExtension("m4a")
    }

    static func cachedFile(chatId: String, messageId: String) -> URL? {
        let url = fileURL(chatId: chatId, messageId: messageId)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func store(_ data: Data, chatId: String, messageId: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(chatId: chatId, messageId: messageId)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Moves a just-sent recording into the cache so the sender can play it offline.
    static func adopt(_ file: URL, chatId: String, messageId: String) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = fileURL(chatId: chatId, messageId: messageId)
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: file, to: url)
        } catch {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func remove(chatId: String, messageId: String) {
        try? FileManager.default.removeItem(at: fileURL(chatId: chatId, messageId: messageId))
    }
}

/// Plays one voice message at a time for the whole app.
/// - Speaker by default; earpiece while the phone is held to the ear (proximity sensor).
/// - Pauses on interruptions (calls, Siri, other apps), when headphones are unplugged,
///   and when the app leaves the foreground.
/// - When a message finishes, playback stops; it never moves on to another one (#168).
@MainActor
@Observable
final class VoicePlayer: NSObject {
    static let shared = VoicePlayer()

    /// Message id currently loaded (playing or paused), if any.
    private(set) var currentId: String?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var rate: VoicePlaybackRate
    /// Voice messages this user has played on this device.
    private(set) var playedIds: Set<String> = []
    /// A download or playback failure for `failedId`, shown briefly in its bubble.
    private(set) var failedId: String?

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var currentChatId: String?
    @ObservationIgnored private var currentMessage: Message?
    @ObservationIgnored private var playReports = VoicePlayReports()
    @ObservationIgnored private var progressTimer: Timer?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var playedOrder: [String] = []
    @ObservationIgnored private var playedUid: String?
    @ObservationIgnored private let media = MediaRepository()
    /// Set by `VoiceRecorder`; nothing plays while recording.
    @ObservationIgnored var isRecording = false

    /// The open thread; leaving it stops its playback.
    @ObservationIgnored private var threadChatId: String?

    override init() {
        let stored = UserDefaults.standard.float(forKey: VoiceSettings.playbackRateKey)
        rate = VoicePlaybackRate(rawValue: stored) ?? .normal
        super.init()
        observeSystemEvents()
    }

    // MARK: Thread context

    /// Called by the open thread when it appears and whenever its messages change.
    func setThread(chatId: String, currentUid: String) {
        threadChatId = chatId
        loadPlayed(uid: currentUid)
    }

    /// The thread closed: stop anything from it.
    func leaveThread(chatId: String) {
        guard threadChatId == chatId else { return }
        if currentChatId == chatId { stop() }
        threadChatId = nil
    }

    /// Pure read (safe in a view body); `setThread` loads the played list.
    func isUnplayed(_ message: Message, currentUid: String) -> Bool {
        VoiceQueue.isUnplayed(message, currentUid: currentUid, playedIds: playedIds)
    }

    // MARK: Controls

    func togglePlay(_ message: Message) {
        if currentId == message.id {
            isPlaying ? pause() : resume()
        } else {
            play(message, from: 0)
        }
    }

    /// Plays `message` starting at `fraction` (0...1) of its length.
    func play(_ message: Message, from fraction: Double = 0) {
        guard !isRecording, message.isVoice, let path = message.mediaPath, !path.isEmpty else { return }
        stop()
        currentId = message.id
        currentChatId = message.chatId
        currentMessage = message
        failedId = nil
        duration = message.durationSeconds ?? 0
        currentTime = duration * min(max(fraction, 0), 1)
        markPlayed(message.id)

        if let url = VoiceAudioCache.cachedFile(chatId: message.chatId, messageId: message.id) {
            start(url: url, fraction: fraction, messageId: message.id)
            return
        }
        isLoading = true
        let chatId = message.chatId
        let messageId = message.id
        loadTask = Task { [media] in
            do {
                let data = try await media.data(path: path, maxSize: VoiceLimits.maxBytes)
                let url = try VoiceAudioCache.store(data, chatId: chatId, messageId: messageId)
                guard !Task.isCancelled, self.currentId == messageId else { return }
                self.isLoading = false
                self.start(url: url, fraction: fraction, messageId: messageId)
            } catch {
                guard !Task.isCancelled, self.currentId == messageId else { return }
                self.fail(messageId)
            }
        }
    }

    func pause() {
        guard let player, isPlaying else { return }
        player.pause()
        currentTime = player.currentTime
        isPlaying = false
        stopProgressTimer()
        endAudio()
    }

    func resume() {
        guard let player, !isPlaying, !isRecording else { return }
        do {
            try VoiceAudioSession.activate()
        } catch {
            return
        }
        beginRouting()
        player.enableRate = true
        player.rate = rate.rawValue
        guard player.play() else {
            endAudio()
            return
        }
        isPlaying = true
        startProgressTimer()
        reportPlayed()
    }

    /// Unloads everything.
    func stop() {
        loadTask?.cancel()
        loadTask = nil
        let wasActive = player != nil
        player?.stop()
        player?.delegate = nil
        player = nil
        stopProgressTimer()
        currentId = nil
        currentChatId = nil
        currentMessage = nil
        isPlaying = false
        isLoading = false
        currentTime = 0
        duration = 0
        if wasActive { endAudio() }
    }

    /// Stops if the loaded message is one of `ids` (e.g. deleted for everyone).
    func stop(ifCurrentIn ids: Set<String>) {
        if let currentId, ids.contains(currentId) { stop() }
    }

    func seek(to fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        guard let player else {
            currentTime = duration * clamped
            return
        }
        player.currentTime = player.duration * clamped
        currentTime = player.currentTime
    }

    func cycleRate() {
        rate = rate.next
        UserDefaults.standard.set(rate.rawValue, forKey: VoiceSettings.playbackRateKey)
        if let player {
            player.enableRate = true
            player.rate = rate.rawValue
        }
    }

    // MARK: Internals

    private func start(url: URL, fraction: Double, messageId: String) {
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.enableRate = true
            player.prepareToPlay()
            if player.duration > 0 {
                duration = player.duration
                player.currentTime = player.duration * min(max(fraction, 0), 0.999)
            }
            self.player = player
            currentTime = player.currentTime
            resume()
            if !isPlaying { fail(messageId) }
        } catch {
            // A corrupt cached file: drop it so the next tap downloads again.
            try? FileManager.default.removeItem(at: url)
            fail(messageId)
        }
    }

    private func fail(_ messageId: String) {
        stop()
        failedId = messageId
        Task {
            try? await Task.sleep(for: .seconds(3))
            if self.failedId == messageId { self.failedId = nil }
        }
    }

    private func startProgressTimer() {
        stopProgressTimer()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    // MARK: Played tracking

    private func loadPlayed(uid: String) {
        guard !uid.isEmpty, playedUid != uid else { return }
        playedUid = uid
        playedOrder = VoicePlayedStore.load(uid: uid)
        playedIds = Set(playedOrder)
    }

    private func markPlayed(_ id: String) {
        guard let uid = playedUid, !playedIds.contains(id) else { return }
        playedIds.insert(id)
        playedOrder.append(id)
        if playedOrder.count > VoicePlayedStore.limit {
            playedOrder.removeFirst(playedOrder.count - VoicePlayedStore.limit)
        }
        VoicePlayedStore.save(playedOrder, uid: uid)
    }

    /// Tells the sender that this person listens to their message. Only once there is sound: a
    /// download that failed was not heard.
    private func reportPlayed() {
        guard let message = currentMessage, let uid = playedUid,
              playReports.shouldReport(message, uid: uid) else { return }
        Task {
            do {
                try await ChatRepository().markPlayed(chatId: message.chatId, messageId: message.id, uid: uid)
            } catch {
                playReports.failed(message, uid: uid)
            }
        }
    }

    // MARK: Routing, proximity, interruptions

    private func beginRouting() {
        let device = UIDevice.current
        if VoiceAudioSession.isBuiltInRoute {
            device.isProximityMonitoringEnabled = true
            VoiceAudioSession.applyRoute(nearEar: device.isProximityMonitoringEnabled && device.proximityState)
        } else {
            device.isProximityMonitoringEnabled = false
            VoiceAudioSession.applyRoute(nearEar: false)
        }
    }

    private func endAudio() {
        // Turning proximity off while the phone is at the ear would leave the screen dark
        // until it is moved away; wait for "far" (handled in the proximity observer).
        if !UIDevice.current.proximityState {
            UIDevice.current.isProximityMonitoringEnabled = false
        }
        VoiceAudioSession.deactivate()
    }

    private func observeSystemEvents() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.proximityChanged() }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began else { return }
            MainActor.assumeIsolated { self?.interrupted() }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated { self?.routeChanged(reason) }
        })
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.interrupted() }
        })
    }

    private func proximityChanged() {
        let near = UIDevice.current.proximityState
        if isPlaying {
            VoiceAudioSession.applyRoute(nearEar: near)
        } else if !near {
            UIDevice.current.isProximityMonitoringEnabled = false
        }
    }

    /// Phone call, Siri, alarm, another app taking audio, app backgrounded:
    /// pause, never auto-resume. A download still in progress is dropped.
    private func interrupted() {
        if isLoading {
            stop()
        } else {
            pause()
        }
    }

    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
        guard isPlaying else { return }
        switch reason {
        case .oldDeviceUnavailable:
            // Headphones unplugged / Bluetooth disconnected: don't blast the speaker.
            pause()
        case .newDeviceAvailable:
            beginRouting()
        default:
            break
        }
    }
}

extension VoicePlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedPlayer = ObjectIdentifier(player)
        Task { @MainActor in
            guard self.player.map(ObjectIdentifier.init) == finishedPlayer else { return }
            self.stop()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let failedPlayer = ObjectIdentifier(player)
        Task { @MainActor in
            guard self.player.map(ObjectIdentifier.init) == failedPlayer, let id = self.currentId else { return }
            self.fail(id)
        }
    }
}
