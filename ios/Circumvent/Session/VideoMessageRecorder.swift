import AVFoundation
import Foundation
import Observation
import UIKit

/// Records one quick video message at a time, starting with the front camera, with a live
/// preview and switching cameras while recording. Anything that interrupts it (a call, the
/// app going to the background) discards the clip and turns the camera off.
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
    /// Nothing more is recorded. The clip waits to be sent or cancelled.
    private(set) var reachedLimit = false
    private(set) var hasSound = false
    private(set) var isSwitchingCamera = false
    private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    /// The camera is on for the user: show the preview.
    var isActive: Bool { phase == .starting || phase == .recording }
    var canSwitchCamera: Bool { rotations.count > 1 && phase == .recording && !reachedLimit && !isSwitchingCamera }

    static let isAvailable = camera(.front) != nil || camera(.back) != nil

    private var position: AVCaptureDevice.Position = .front
    /// For each camera, how to turn its picture so it is upright.
    private var rotations: [AVCaptureDevice.Position: AVCaptureDevice.RotationCoordinator] = [:]
    @ObservationIgnored private var engine: VideoMessageEngine?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var onLimit: () -> Void = {}
    @ObservationIgnored private var onFailure: (Failure) -> Void = { _ in }

    static func camera(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    /// Call only after camera permission is granted. Without microphone permission the video
    /// has no sound. `onFailure` comes after the clip was discarded.
    func start(onLimit: @escaping () -> Void, onFailure: @escaping (Failure) -> Void) {
        guard phase == .idle else { return }
        let cameras = [Self.camera(.front), Self.camera(.back)].compactMap { $0 }
        guard let first = cameras.first else {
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
        rotations = Dictionary(uniqueKeysWithValues: cameras.map {
            ($0.position, AVCaptureDevice.RotationCoordinator(device: $0, previewLayer: layer))
        })
        position = first.position
        elapsed = 0
        reachedLimit = false
        isSwitchingCamera = false
        phase = .starting
        observeInterruptions(of: engine.session)
        engine.start(camera: first, angle: captureAngle, withSound: hasSound)
    }

    func switchCamera() {
        guard canSwitchCamera, let engine else { return }
        let next: AVCaptureDevice.Position = position == .front ? .back : .front
        guard let camera = Self.camera(next), let angle = rotations[next]?.videoRotationAngleForHorizonLevelCapture
        else { return }
        isSwitchingCamera = true
        engine.switchCamera(to: camera, angle: angle)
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
        rotations[position]?.videoRotationAngleForHorizonLevelCapture ?? 90
    }

    private func handle(_ event: VideoMessageEngine.Event) {
        guard isActive else { return }
        switch event {
        case .running:
            turnPreview()
            // Read again: by now the phone knows how it is held.
            engine?.record(angle: captureAngle)
        case .progress(let seconds):
            phase = .recording
            // Tenths are all the timer needs.
            let rounded = (seconds * 10).rounded(.down) / 10
            if rounded != elapsed { elapsed = rounded }
        case .reachedLimit:
            guard !reachedLimit else { return }
            elapsed = VideoMessageLimits.maxDuration
            reachedLimit = true
            onLimit()
        case .switched(let newPosition):
            position = newPosition
            isSwitchingCamera = false
            turnPreview()
        case .failed:
            fail(.cameraFailed)
        }
    }

    private func turnPreview() {
        guard let connection = previewLayer?.connection,
              let angle = rotations[position]?.videoRotationAngleForHorizonLevelPreview,
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    private func fail(_ failure: Failure) {
        guard isActive else { return }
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
        rotations = [:]
        elapsed = 0
        reachedLimit = false
        isSwitchingCamera = false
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
        case switched(AVCaptureDevice.Position)
        case failed
    }

    let session = AVCaptureSession()
    /// Set before `start`. Called on the main thread.
    var onEvent: @MainActor (Event) -> Void = { _ in }

    private let queue = DispatchQueue(label: "com.ktw.circumvent.video-message", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var cameraInput: AVCaptureDeviceInput?
    private var writer: VideoMessageWriter?
    private var angle: CGFloat = 90
    /// Frames still on their way from before the picture was turned.
    private var framesToSkip = 0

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
            guard writer == nil else { return }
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

    /// Keeps the current camera if the other one can't be used.
    func switchCamera(to camera: AVCaptureDevice, angle: CGFloat) {
        queue.async { [self] in
            guard let old = cameraInput else { return }
            if let new = try? AVCaptureDeviceInput(device: camera) {
                session.beginConfiguration()
                session.removeInput(old)
                if session.canAddInput(new) {
                    session.addInput(new)
                    cameraInput = new
                    self.angle = angle
                } else if session.canAddInput(old) {
                    session.addInput(old)
                }
                turnFrames()
                session.commitConfiguration()
            }
            send(.switched(cameraInput?.device.position ?? camera.position))
        }
    }

    func finish(_ completion: @escaping @MainActor (URL?) -> Void) {
        queue.async { [self] in
            let writer = self.writer
            self.writer = nil
            session.stopRunning()
            guard let writer else {
                Self.onMain { completion(nil) }
                return
            }
            writer.finish { url in Self.onMain { completion(url) } }
        }
    }

    func cancel(_ completion: @escaping @MainActor () -> Void) {
        queue.async { [self] in
            writer?.cancel()
            writer = nil
            session.stopRunning()
            Self.onMain(completion)
        }
    }

    private func configure(camera: AVCaptureDevice, withSound: Bool) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // The recorder sets up the audio session, like for voice messages.
        session.automaticallyConfiguresApplicationAudioSession = false
        guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input),
              session.canAddOutput(videoOutput) else { return false }
        session.addInput(input)
        cameraInput = input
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

    /// The frames themselves are turned, since one file can't have a different rotation for
    /// each camera. Not mirrored, like videos from the Camera app.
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
