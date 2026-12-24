import AVFoundation
import Foundation

/// Writes camera frames and microphone sound into one MP4 of at most `maxDuration`. The file
/// goes on when the camera is switched, which `AVCaptureMovieFileOutput` can't do.
/// Not thread-safe: use it from one queue.
final class VideoMessageWriter {
    enum VideoResult: Equatable {
        /// Seconds recorded so far.
        case recording(TimeInterval)
        case reachedLimit
        case failed
    }

    let url: URL
    private let audioSettings: [String: Any]?
    private let maxDuration: TimeInterval
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var startTime = CMTime.zero
    private var lastVideoTime = CMTime.negativeInfinity
    private var isOver = false

    /// `audioSettings` is nil for a video without sound.
    init(audioSettings: [String: Any]?, maxDuration: TimeInterval = VideoMessageLimits.maxDuration) {
        self.audioSettings = audioSettings
        self.maxDuration = maxDuration
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("circumvent-video-message-\(UUID().uuidString).mp4")
    }

    /// The first frame starts the clip and sets its size. Later frames of another shape are
    /// cropped to it.
    func appendVideo(_ frame: CMSampleBuffer) -> VideoResult {
        guard !isOver else { return .reachedLimit }
        let time = CMSampleBufferGetPresentationTimeStamp(frame)
        if writer == nil, !start(with: frame, at: time) { return .failed }
        guard let writer, let videoInput, writer.status == .writing else { return .failed }
        let elapsed = (time - startTime).seconds
        guard elapsed < maxDuration else {
            isOver = true
            return .reachedLimit
        }
        if time > lastVideoTime, videoInput.isReadyForMoreMediaData {
            guard videoInput.append(frame) else { return .failed }
            lastVideoTime = time
        }
        return .recording(max(0, elapsed))
    }

    func appendAudio(_ sound: CMSampleBuffer) {
        guard !isOver, let writer, writer.status == .writing, let audioInput,
              CMSampleBufferGetPresentationTimeStamp(sound) >= startTime,
              audioInput.isReadyForMoreMediaData else { return }
        audioInput.append(sound)
    }

    /// Calls back on any queue, with nil (and no file left) if the clip couldn't be written.
    func finish(_ completion: @escaping (URL?) -> Void) {
        isOver = true
        guard let writer, writer.status == .writing else {
            cancel()
            completion(nil)
            return
        }
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        writer.finishWriting { [url] in
            guard writer.status == .completed else {
                try? FileManager.default.removeItem(at: url)
                completion(nil)
                return
            }
            completion(url)
        }
    }

    /// Throws the clip away.
    func cancel() {
        isOver = true
        if let writer, writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }

    private func start(with frame: CMSampleBuffer, at time: CMTime) -> Bool {
        guard let format = CMSampleBufferGetFormatDescription(frame),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let size = CMVideoFormatDescriptionGetDimensions(format)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
            // High, because the outbox compresses the clip again like any other video.
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000]
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { return false }
        writer.add(video)
        if let audioSettings, writer.canApply(outputSettings: audioSettings, forMediaType: .audio) {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            audio.expectsMediaDataInRealTime = true
            if writer.canAdd(audio) {
                writer.add(audio)
                audioInput = audio
            }
        }
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: time)
        startTime = time
        videoInput = video
        self.writer = writer
        return true
    }
}
