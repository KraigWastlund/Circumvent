import AVFoundation
import Foundation
import Observation
import UIKit

/// Records one quick video message at a time with the front camera, with a live preview.
/// Anything that interrupts it (a call, the app going to the background) discards the clip and
/// turns the camera off, unless the clip already has its full length.
@MainActor
@Observable
final class VideoMessageRecorder {
    enum Phase: Equatable {
        case idle
        /// The camera is being turned on; nothing is recorded yet.
        case starting
        case recording
        /// Saving or discarding the clip and turning the camera off.
        case finishing
    }

    enum Failure {
        case interrupted
        case cameraFailed
    }

    private(set) var phase: Phase = .idle
    private(set) var elapsed: TimeInterval = 0
    /// The camera is off and the clip waits to be sent or cancelled.
    private(set) var reachedLimit = false
    private(set) var hasSound = false
    private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    /// A clip is being recorded, or waits to be sent or cancelled.
    var isActive: Bool { phase == .starting || phase == .recording }

    static let isAvailable = frontCamera != nil

    /// How to turn the picture so it is upright.
    @ObservationIgnored private var rotation: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var engine: VideoMessageEngine?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var onLimit: () -> Void = {}
    @ObservationIgnored private var onFailure: (Failure) -> Void = { _ in }

    /// The only camera ever used for these.
    private static var frontCamera: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    }

    /// Call only after camera permission is granted. Without microphone permission the video
    /// has no sound. `onFailure` comes after the clip was discarded.
    func start(onLimit: @escaping () -> Void, onFailure: @escaping (Failure) -> Void) {
        guard phase == .idle else { return }
        guard let camera = Self.frontCamera else {
            onFailure(.cameraFailed)
            return
        }
        VoicePlayer.shared.stop()
        VoicePlayer.shared.isRecording = true
        // Without sound, music that is playing is left alone.
        hasSound = MicrophonePermission.current == .granted && (try? VoiceAudioSession.activate()) != nil

        let engine = VideoMessageEngine()
        engine.onEvent = { [weak self, weak engine] event in
            guard let self, let engine, self.engine === engine else { return }
            self.handle(event)
        }
        let layer = AVCaptureVideoPreviewLayer(session: engine.session)
        layer.videoGravity = .resizeAspectFill
        self.engine = engine
        self.onLimit = onLimit
        self.onFailure = onFailure
        previewLayer = layer
        rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: layer)
        elapsed = 0
        reachedLimit = false
        phase = .starting
        observeInterruptions(of: engine.session)
        engine.start(camera: camera, angle: captureAngle, withSound: hasSound)
    }

    /// Throws the clip away.
    func cancel() {
        guard isActive, let engine else { return }
        phase = .finishing
        engine.cancel { [self] in reset() }
    }

    /// Stops and returns the clip, which the caller then owns, or nil if there is none.
    func finish() async -> URL? {
        guard isActive, let engine else { return nil }
        phase = .finishing
        let url = await withCheckedContinuation { continuation in
            engine.finish { continuation.resume(returning: $0) }
        }
        reset()
        return url
    }

    private var captureAngle: CGFloat {
        rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
    }

    private func handle(_ event: VideoMessageEngine.Event) {
        guard isActive else { return }
        switch event {
        case .running:
            turnPreview()
            // Read again: by now the phone knows how it is held.
            engine?.record(angle: captureAngle)
        case .progress(let seconds):
            guard !reachedLimit else { return }
            phase = .recording
            // Tenths are all the timer needs.
            let rounded = (seconds * 10).rounded(.down) / 10
            if rounded != elapsed { elapsed = rounded }
        case .reachedLimit:
            guard !reachedLimit else { return }
            elapsed = VideoMessageLimits.maxDuration
            reachedLimit = true
            engine?.stop()
            onLimit()
        case .failed:
            fail(.cameraFailed)
        }
    }

    private func turnPreview() {
        guard let connection = previewLayer?.connection,
              let angle = rotation?.videoRotationAngleForHorizonLevelPreview,
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    /// A clip with its full length is kept: nothing about it needs the camera any more.
    private func fail(_ failure: Failure) {
        guard isActive, !reachedLimit else { return }
        let report = onFailure
        cancel()
        report(failure)
    }

    /// The camera is off by now, so the audio session can be let go.
    private func reset() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        engine = nil
        onLimit = {}
        onFailure = { _ in }
        previewLayer = nil
        rotation = nil
        elapsed = 0
        reachedLimit = false
        phase = .idle
        VoicePlayer.shared.isRecording = false
        if hasSound { VoiceAudioSession.deactivate() }
        hasSound = false
    }

    private func observeInterruptions(of session: AVCaptureSession) {
        let center = NotificationCenter.default
        let events: [(Notification.Name, Any?, Failure)] = [
            (AVCaptureSession.wasInterruptedNotification, session, .interrupted),
            (AVCaptureSession.runtimeErrorNotification, session, .cameraFailed),
            (UIApplication.didEnterBackgroundNotification, nil, .interrupted)
        ]
        observers = events.map { name, object, failure in
            center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fail(failure) }
            }
        }
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began else { return }
            MainActor.assumeIsolated { self?.fail(.interrupted) }
        })
    }
}

/// The camera and microphone of one recording. Everything here happens on its own queue,
/// because turning the camera on and off takes a moment. Used once.
private final class VideoMessageEngine: NSObject, @unchecked Sendable {
    enum Event {
        /// The camera is on; `record` starts the clip.
        case running
        case progress(TimeInterval)
        case reachedLimit
        case failed
    }

    let session = AVCaptureSession()
    /// Set before `start`. Called on the main thread.
    var onEvent: @MainActor (Event) -> Void = { _ in }

    private let queue = DispatchQueue(label: "com.ktw.circumvent.video-message", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var writer: VideoMessageWriter?
    private var angle: CGFloat = 90
    /// Frames still on their way from before the picture was turned.
    private var framesToSkip = 0
    /// Recording is over; `isSaved` follows once `clip` is written, or nil if there is none.
    private var isClosed = false
    private var isSaved = false
    private var isCancelled = false
    private var clip: URL?
    private var onSaved: (@MainActor (URL?) -> Void)?

    func start(camera: AVCaptureDevice, angle: CGFloat, withSound: Bool) {
        queue.async { [self] in
            self.angle = angle
            guard configure(camera: camera, withSound: withSound) else {
                send(.failed)
                return
            }
            session.startRunning()
            send(session.isRunning ? .running : .failed)
        }
    }

    func record(angle: CGFloat) {
        queue.async { [self] in
            guard writer == nil, !isClosed, !isCancelled else { return }
            if angle != self.angle {
                self.angle = angle
                turnFrames()
                framesToSkip = 3
            }
            let hasAudio = session.outputs.contains(audioOutput)
            writer = VideoMessageWriter(
                audioSettings: hasAudio ? audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mp4) : nil
            )
        }
    }

    /// Turns the camera off and saves the clip, which then waits for `finish` or `cancel`.
    func stop() {
        queue.async { [self] in close() }
    }

    func finish(_ completion: @escaping @MainActor (URL?) -> Void) {
        queue.async { [self] in
            onSaved = completion
            close()
            deliver()
        }
    }

    func cancel(_ completion: @escaping @MainActor () -> Void) {
        queue.async { [self] in
            isCancelled = true
            writer?.cancel()
            writer = nil
            session.stopRunning()
            removeSavedClip()
            Self.onMain(completion)
        }
    }

    private func close() {
        guard !isClosed else { return }
        isClosed = true
        session.stopRunning()
        guard let writer else {
            isSaved = true
            return
        }
        self.writer = nil
        writer.finish { url in
            self.queue.async { [self] in
                clip = url
                isSaved = true
                if isCancelled { removeSavedClip() } else { deliver() }
            }
        }
    }

    /// Hands the clip over once it is both saved and asked for.
    private func deliver() {
        guard isSaved, let onSaved else { return }
        self.onSaved = nil
        let url = clip
        clip = nil
        Self.onMain { onSaved(url) }
    }

    private func removeSavedClip() {
        if let clip { try? FileManager.default.removeItem(at: clip) }
        clip = nil
    }

    private func configure(camera: AVCaptureDevice, withSound: Bool) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // The recorder sets up the audio session, like for voice messages.
        session.automaticallyConfiguresApplicationAudioSession = false
        guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input),
              session.canAddOutput(videoOutput) else { return false }
        session.addInput(input)
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(videoOutput)
        turnFrames()

        if withSound, let microphone = AVCaptureDevice.default(for: .audio),
           let soundInput = try? AVCaptureDeviceInput(device: microphone),
           session.canAddInput(soundInput), session.canAddOutput(audioOutput) {
            session.addInput(soundInput)
            audioOutput.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(audioOutput)
        }
        return true
    }

    /// The frames themselves are turned. Not mirrored, like videos from the Camera app.
    private func turnFrames() {
        guard let connection = videoOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func send(_ event: Event) {
        Self.onMain { [self] in onEvent(event) }
    }

    /// In order, unlike tasks.
    private static func onMain(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }
}

extension VideoMessageEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let writer else { return }
        guard output === videoOutput else {
            writer.appendAudio(sampleBuffer)
            return
        }
        guard framesToSkip == 0 else {
            framesToSkip -= 1
            return
        }
        switch writer.appendVideo(sampleBuffer) {
        case .recording(let seconds): send(.progress(seconds))
        case .reachedLimit: send(.reachedLimit)
        case .failed: send(.failed)
        }
    }
}
