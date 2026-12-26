import AVFoundation
import Foundation
@preconcurrency import WebRTC

/// Voice chat with WebRTC. The sound goes straight from one device to the other, encrypted.
@MainActor
final class WebRTCVoice: VoiceEngine {
    private struct NoConnection: Error {}

    /// Changing the audio of the device can take a moment, so not on the main thread.
    private nonisolated static let queue = DispatchQueue(label: "com.ktw.circumvent.game-voice", qos: .userInitiated)
    /// Made once, away from the main thread, when someone uses voice chat for the first time.
    private nonisolated static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory()
    }()

    private var microphone: RTCAudioTrack?
    private var isMicrophoneOn = false
    /// Goes up with each start and stop, so a slow start doesn't undo a stop.
    private var turn = 0
    private var isRunning = false
    /// Whether `takeAudio` was queued, so it has to be given back.
    private var hasTakenAudio = false
    /// How many are running. With Play Again, the next game's voice chat starts before the last one's stops.
    private static var running = 0
    /// The same for those that took the audio. Only on `queue`.
    private nonisolated(unsafe) static var holders = 0

    nonisolated init() {}

    func start() async throws {
        turn += 1
        let turn = turn
        if !isRunning {
            isRunning = true
            Self.running += 1
        }
        VoicePlayer.shared.stop()
        await GameSounds.shareAudio(true)
        // Stopped in the meantime, before there was anything to give back.
        guard turn == self.turn else { return }
        hasTakenAudio = true
        let result: Result<RTCAudioTrack, Error> = await withCheckedContinuation { continuation in
            Self.queue.async {
                continuation.resume(returning: Result {
                    try Self.takeAudio()
                    let source = Self.factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
                    let track = Self.factory.audioTrack(with: source, trackId: "voice")
                    track.isEnabled = false
                    return track
                })
            }
        }
        // Stopped in the meantime. The stop was queued after this and gave the audio back.
        guard turn == self.turn else { return }
        microphone = try result.get()
        microphone?.isEnabled = isMicrophoneOn
    }

    func setMicrophone(_ isOn: Bool) {
        isMicrophoneOn = isOn
        microphone?.isEnabled = isOn
    }

    func connect(_ onEvent: @escaping @MainActor (VoicePeerEvent) -> Void) throws -> VoicePeer {
        guard let microphone, let peer = WebRTCPeer(factory: Self.factory, microphone: microphone, onEvent: onEvent) else {
            throw NoConnection()
        }
        return peer
    }

    func stop() {
        turn += 1
        if isRunning {
            isRunning = false
            Self.running -= 1
        }
        let givesBack = hasTakenAudio
        hasTakenAudio = false
        isMicrophoneOn = false
        microphone?.isEnabled = false
        microphone = nil
        Task {
            if givesBack {
                await withCheckedContinuation { continuation in
                    Self.queue.async {
                        Self.giveAudioBack()
                        continuation.resume()
                    }
                }
            }
            // Unless it was turned on again, here or in the next game.
            if Self.running == 0 { await GameSounds.shareAudio(false) }
        }
    }

    #if DEBUG
    /// Without the device's audio.
    static func testPeer(_ onEvent: @escaping @MainActor (VoicePeerEvent) -> Void = { _ in }) throws -> VoicePeer {
        RTCAudioSession.sharedInstance().useManualAudio = true
        let source = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let track = factory.audioTrack(with: source, trackId: "voice")
        guard let peer = WebRTCPeer(factory: factory, microphone: track, onEvent: onEvent) else { throw NoConnection() }
        return peer
    }
    #endif

    /// Through the speaker, unless there are headphones, and without hearing oneself come back.
    private nonisolated static func takeAudio() throws {
        holders += 1
        let configuration = RTCAudioSessionConfiguration.webRTC()
        configuration.category = AVAudioSession.Category.playAndRecord.rawValue
        configuration.mode = AVAudioSession.Mode.voiceChat.rawValue
        configuration.categoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
        // WebRTC sets it once more when the sound begins.
        RTCAudioSessionConfiguration.setWebRTC(configuration)
        let session = RTCAudioSession.sharedInstance()
        session.useManualAudio = true
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try session.setConfiguration(configuration, active: true)
        // The game has haptics, which a microphone in use would silence.
        try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
        session.isAudioEnabled = true
    }

    private nonisolated static func giveAudioBack() {
        let session = RTCAudioSession.sharedInstance()
        holders -= 1
        // The next game's voice chat may already use it. The session counts too, and stays active for that one.
        if holders == 0 { session.isAudioEnabled = false }
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try? session.setActive(false)
    }
}

@MainActor
private final class WebRTCPeer: NSObject, VoicePeer {
    private struct Failed: Error {}

    private let connection: RTCPeerConnection
    private let onEvent: @MainActor (VoicePeerEvent) -> Void
    private var isAudible = false

    init?(factory: RTCPeerConnectionFactory, microphone: RTCAudioTrack, onEvent: @escaping @MainActor (VoicePeerEvent) -> Void) {
        let configuration = RTCConfiguration()
        configuration.iceServers = [RTCIceServer(urlStrings: GameVoice.stunServers)]
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .maxBundle
        // Also finds a way after a change from Wi-Fi to mobile data.
        configuration.continualGatheringPolicy = .gatherContinually
        guard let connection = factory.peerConnection(with: configuration, constraints: Self.constraints(), delegate: nil) else {
            return nil
        }
        self.connection = connection
        self.onEvent = onEvent
        super.init()
        connection.delegate = self
        // Both directions in one; the side that answers uses the same one.
        guard connection.add(microphone, streamIds: ["voice"]) != nil else {
            connection.close()
            return nil
        }
    }

    private static func constraints(isRestart: Bool = false) -> RTCMediaConstraints {
        RTCMediaConstraints(
            mandatoryConstraints: isRestart ? [kRTCMediaConstraintsIceRestart: kRTCMediaConstraintsValueTrue] : nil,
            optionalConstraints: nil
        )
    }

    func offer(isRestart: Bool) async throws -> String {
        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            connection.offer(for: Self.constraints(isRestart: isRestart)) { Self.finish(continuation, $0, $1) }
        }
        try await setLocal(offer)
        return offer.sdp
    }

    func answer(_ offer: String) async throws -> String {
        try await setRemote(RTCSessionDescription(type: .offer, sdp: offer))
        let answer: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            connection.answer(for: Self.constraints()) { Self.finish(continuation, $0, $1) }
        }
        try await setLocal(answer)
        return answer.sdp
    }

    func accept(answer: String) async throws {
        try await setRemote(RTCSessionDescription(type: .answer, sdp: answer))
    }

    func add(_ candidate: VoiceCandidate) async throws {
        let candidate = RTCIceCandidate(
            sdp: candidate.candidate, sdpMLineIndex: Int32(clamping: candidate.sdpMLineIndex), sdpMid: candidate.sdpMid
        )
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.add(candidate) { Self.finish(continuation, $0) }
        }
    }

    private func setLocal(_ description: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.setLocalDescription(description) { Self.finish(continuation, $0) }
        }
    }

    private func setRemote(_ description: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.setRemoteDescription(description) { Self.finish(continuation, $0) }
        }
        setAudible(isAudible)
    }

    private nonisolated static func finish(
        _ continuation: CheckedContinuation<RTCSessionDescription, Error>, _ description: RTCSessionDescription?, _ error: Error?
    ) {
        if let description { continuation.resume(returning: description) } else { continuation.resume(throwing: error ?? Failed()) }
    }

    private nonisolated static func finish(_ continuation: CheckedContinuation<Void, Error>, _ error: Error?) {
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    func setAudible(_ isAudible: Bool) {
        self.isAudible = isAudible
        connection.receivers.forEach { $0.track?.isEnabled = isAudible }
    }

    func levels() async -> (theirs: Double, own: Double) {
        await withCheckedContinuation { continuation in
            connection.statistics { report in
                func level(_ type: String) -> Double {
                    report.statistics.values.filter { $0.type == type }
                        .compactMap { ($0.values["audioLevel"] as? NSNumber)?.doubleValue }.max() ?? 0
                }
                continuation.resume(returning: (level("inbound-rtp"), level("media-source")))
            }
        }
    }

    func close() {
        connection.delegate = nil
        connection.close()
    }

    /// WebRTC calls from a thread of its own. In the order things happened.
    private nonisolated func report(_ event: VoicePeerEvent) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onEvent(event) } }
    }
}

extension WebRTCPeer: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        switch newState {
        case .connected: report(.connected)
        case .failed: report(.failed)
        // It often comes back by itself; if not, it fails.
        default: break
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        report(.candidate(VoiceCandidate(
            candidate: candidate.sdp, sdpMid: candidate.sdpMid ?? "0", sdpMLineIndex: Int(candidate.sdpMLineIndex)
        )))
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
