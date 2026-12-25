import AVFoundation
import Foundation

/// Writes camera frames and microphone sound into one small MP4 of at most `maxDuration`, which
/// is sent as it is (see `VideoProcessor.prepareRecorded`).
/// Not thread-safe: use it from one queue.
final class VideoMessageWriter {
    enum VideoResult: Equatable {
        /// Seconds recorded so far.
        case recording(TimeInterval)
        case reachedLimit
        case failed
    }

    /// The short side of the picture. Bigger frames are scaled down to it, smaller ones are kept.
    static let maxShortSide = 480
    static let videoBitRate = 1_000_000
    /// Fixed instead of what the microphone suggests, which has a much higher bit rate.
    /// Any microphone's sound is converted to this.
    static let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64_000
    ]

    let url: URL
    private let hasSound: Bool
    private let maxDuration: TimeInterval
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var startTime = CMTime.zero
    private var lastVideoTime = CMTime.negativeInfinity
    private var isOver = false

    init(hasSound: Bool, maxDuration: TimeInterval = VideoMessageLimits.maxDuration) {
        self.hasSound = hasSound
        self.maxDuration = maxDuration
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("circumvent-video-message-\(UUID().uuidString).mp4")
    }

    /// The first frame starts the clip and sets its shape.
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

    /// The size to encode frames of `width` x `height` at. Even numbers, as H.264 needs.
    static func outputSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let scale = min(1, Double(maxShortSide) / Double(max(1, min(width, height))))
        func scaled(_ side: Int) -> Int { max(2, Int((Double(side) * scale / 2).rounded()) * 2) }
        return (scaled(width), scaled(height))
    }

    private func start(with frame: CMSampleBuffer, at time: CMTime) -> Bool {
        guard let format = CMSampleBufferGetFormatDescription(frame),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        writer.shouldOptimizeForNetworkUse = true
        let frameSize = CMVideoFormatDescriptionGetDimensions(format)
        let size = Self.outputSize(width: Int(frameSize.width), height: Int(frameSize.height))
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            // Fill, so that rounding the size to even numbers leaves no black line at the edge.
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Self.videoBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ] as [String: Any]
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { return false }
        writer.add(video)
        if hasSound, writer.canApply(outputSettings: Self.audioSettings, forMediaType: .audio) {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings)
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
