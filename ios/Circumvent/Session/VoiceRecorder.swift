import AVFoundation
import Foundation
import Observation
import UIKit

/// A finished recording ready to hand to `MediaOutbox.sendVoice`.
struct VoiceRecording: Equatable, Sendable {
    let fileURL: URL
    let durationSeconds: Double
    let waveform: [Float]
    let sizeBytes: Int
}

/// Shared audio-session setup for recording and playback.
enum VoiceAudioSession {
    /// `.playAndRecord` so playback can switch between speaker and earpiece without
    /// changing category mid-play. Bluetooth/AirPlay headphones keep full quality (A2DP).
    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .allowAirPlay])
        try session.setActive(true)
    }

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// True when audio goes to the phone itself (no headphones, Bluetooth, AirPlay, car…).
    static var isBuiltInRoute: Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard !outputs.isEmpty else { return true }
        return outputs.allSatisfy { $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver }
    }

    /// Speaker unless the phone is at the ear. Headphones etc. are left alone.
    static func applyRoute(nearEar: Bool) {
        guard isBuiltInRoute else {
            try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
            return
        }
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(nearEar ? .none : .speaker)
    }
}

enum MicrophonePermission {
    case granted
    case denied
    case undetermined

    static var current: MicrophonePermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    static func request() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}

/// Records one voice message at a time (AAC in `.m4a`) with live meter levels.
/// Interruptions (calls, Siri, other audio), headphones being unplugged, and the app going
/// to the background pause the recording so it can still be sent or cancelled.
@MainActor
@Observable
final class VoiceRecorder {
    enum Phase: Equatable {
        case idle
        case recording
        /// Stopped early, with a short reason shown in the bar. Send or Cancel finishes it.
        case paused(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var elapsed: TimeInterval = 0
    /// Recent levels for the live waveform (newest last).
    private(set) var liveLevels: [Float] = []

    var isActive: Bool { phase != .idle }

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var levels: [Float] = []
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    static let liveBarCount = 40

    /// Starts recording. Call only after microphone permission is granted.
    func start() throws {
        guard phase == .idle else { return }
        VoicePlayer.shared.stop()
        VoicePlayer.shared.isRecording = true
        do {
            try VoiceAudioSession.activate()
        } catch {
            VoicePlayer.shared.isRecording = false
            throw error
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 22_050,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        let recorder: AVAudioRecorder
        do {
            recorder = try AVAudioRecorder(url: url, settings: settings)
        } catch {
            VoicePlayer.shared.isRecording = false
            VoiceAudioSession.deactivate()
            throw error
        }
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            VoicePlayer.shared.isRecording = false
            VoiceAudioSession.deactivate()
            try? FileManager.default.removeItem(at: url)
            throw MediaError.uploadFailed("Couldn't start recording.")
        }
        self.recorder = recorder
        fileURL = url
        levels = []
        liveLevels = []
        elapsed = 0
        phase = .recording
        UIApplication.shared.isIdleTimerDisabled = true
        startMeterTimer()
        observeInterruptions()
    }

    /// Pauses and shows `reason`; the recording is kept.
    func pause(reason: String) {
        guard phase == .recording, let recorder else { return }
        recorder.pause()
        elapsed = recorder.currentTime
        stopMeterTimer()
        phase = .paused(reason)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func resume() {
        guard case .paused = phase, let recorder, elapsed < VoiceLimits.maxDuration else { return }
        try? VoiceAudioSession.activate()
        guard recorder.record() else { return }
        phase = .recording
        UIApplication.shared.isIdleTimerDisabled = true
        startMeterTimer()
    }

    /// Throws the recording away.
    func cancel() {
        guard phase != .idle else { return }
        recorder?.stop()
        recorder?.deleteRecording()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        reset()
    }

    /// Stops and returns the recording, or nil if it was too short (it is then deleted).
    func finish(minDuration: TimeInterval = VoiceLimits.minDuration) -> VoiceRecording? {
        guard phase != .idle, let recorder, let fileURL else {
            reset()
            return nil
        }
        let duration = max(recorder.currentTime, elapsed)
        recorder.stop()
        let waveform = VoiceWaveform.downsample(levels)
        reset()
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        guard duration >= minDuration, size > 0 else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        return VoiceRecording(fileURL: fileURL, durationSeconds: duration, waveform: waveform, sizeBytes: size)
    }

    private func reset() {
        stopMeterTimer()
        removeObservers()
        recorder = nil
        fileURL = nil
        levels = []
        liveLevels = []
        elapsed = 0
        phase = .idle
        UIApplication.shared.isIdleTimerDisabled = false
        VoicePlayer.shared.isRecording = false
        VoiceAudioSession.deactivate()
    }

    // MARK: Metering

    private func startMeterTimer() {
        stopMeterTimer()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func tick() {
        guard phase == .recording, let recorder else { return }
        recorder.updateMeters()
        let level = VoiceWaveform.level(fromDecibels: recorder.averagePower(forChannel: 0))
        levels.append(level)
        var live = liveLevels
        live.append(level)
        if live.count > Self.liveBarCount { live.removeFirst(live.count - Self.liveBarCount) }
        liveLevels = live
        elapsed = recorder.currentTime
        if elapsed >= VoiceLimits.maxDuration {
            pause(reason: "Maximum length reached")
        }
    }

    // MARK: Interruptions

    private func observeInterruptions() {
        removeObservers()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began else { return }
            MainActor.assumeIsolated { self?.pause(reason: "Recording paused") }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { self?.pause(reason: "Recording paused") }
        })
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause(reason: "Recording paused") }
        })
    }

    private func removeObservers() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }
}
