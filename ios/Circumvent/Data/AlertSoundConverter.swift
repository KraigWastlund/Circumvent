import AVFoundation

/// Turns a recording or audio file into one iOS can play as a notification sound: 16-bit
/// Linear PCM in a .caf file, under 30 seconds.
enum AlertSoundConverter {
    struct Output: Equatable, Sendable {
        let fileURL: URL
        let duration: TimeInterval
        /// The original was longer.
        let isTrimmed: Bool
    }

    enum Failure: LocalizedError {
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .unreadable: return "That file can't be used as a sound. Try another audio file."
            case .empty: return "There's no sound in that file."
            }
        }
    }

    private static let sampleRate = 44_100.0
    private static let blockSize: AVAudioFrameCount = 16_384

    /// Writes to a new temporary file. Slow for long files; don't call it on the main thread.
    static func convert(_ source: URL, maxDuration: TimeInterval = AlertSound.maxDuration) throws -> Output {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("alert-\(UUID().uuidString)")
            .appendingPathExtension("caf")
        do {
            let limit = AVAudioFramePosition(maxDuration * sampleRate)
            let (written, isTrimmed) = try write(source, to: url, limit: limit)
            guard written > 0 else { throw Failure.empty }
            return Output(fileURL: url, duration: Double(written) / sampleRate, isTrimmed: isTrimmed)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error is Failure ? error : Failure.unreadable
        }
    }

    /// Its own function, so the output file is closed, and its header complete, on return.
    private static func write(
        _ source: URL,
        to url: URL,
        limit: AVAudioFramePosition
    ) throws -> (written: AVAudioFramePosition, isTrimmed: Bool) {
        let input = try AVAudioFile(forReading: source)
        let output = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        guard input.processingFormat.sampleRate > 0,
              let converter = AVAudioConverter(from: input.processingFormat, to: output.processingFormat),
              let readBuffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: blockSize),
              let writeBuffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: blockSize)
        else { throw Failure.unreadable }
        converter.downmix = true

        var written: AVAudioFramePosition = 0
        var readError: Error?
        while true {
            var conversionError: NSError?
            writeBuffer.frameLength = 0
            let status = converter.convert(to: writeBuffer, error: &conversionError) { _, inputStatus in
                guard input.framePosition < input.length else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try input.read(into: readBuffer)
                } catch {
                    readError = error
                }
                guard readError == nil, readBuffer.frameLength > 0 else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return readBuffer
            }
            if let error = readError ?? conversionError { throw error }
            let room = limit - written
            if AVAudioFramePosition(writeBuffer.frameLength) > room {
                writeBuffer.frameLength = AVAudioFrameCount(room)
                if room > 0 { try output.write(from: writeBuffer) }
                return (limit, true)
            }
            if writeBuffer.frameLength > 0 {
                try output.write(from: writeBuffer)
                written += AVAudioFramePosition(writeBuffer.frameLength)
            }
            if status != .haveData { return (written, false) }
        }
    }
}
