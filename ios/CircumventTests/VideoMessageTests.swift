import AVFoundation
import XCTest
@testable import Circumvent

final class VideoMessageTests: XCTestCase {
    // MARK: Hold

    private func action(_ offset: CGFloat, limit: Bool = false) -> VideoMessageHold.Action {
        VideoMessageHold.action(offset: offset, cancelDistance: 110, reachedLimit: limit)
    }

    func testSlidingLeftFarEnoughCancels() {
        XCTAssertEqual(action(0), .keepRecording)
        XCTAssertEqual(action(-109), .keepRecording)
        XCTAssertEqual(action(-110), .cancel)
        XCTAssertEqual(action(-110, limit: true), .cancel)
    }

    func testFullLengthSendsUnlessSlidingToCancel() {
        XCTAssertEqual(action(0, limit: true), .send)
        XCTAssertEqual(action(-10, limit: true), .send)
        XCTAssertEqual(action(-60, limit: true), .keepRecording)
    }

    // MARK: Writer

    func testClipStopsAtLimitAndCanBeSent() async throws {
        let writer = VideoMessageWriter(hasSound: false, maxDuration: 1)
        var results: [VideoMessageWriter.VideoResult] = []
        for index in 0..<40 {
            let frame = try makeFrame(width: 180, height: 320, time: 100 + Double(index) / 30)
            results.append(writer.appendVideo(frame))
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(results.first, .recording(0))
        XCTAssertFalse(results.contains(.failed))
        XCTAssertEqual(results.last, .reachedLimit)

        let finished = await finish(writer)
        let url = try XCTUnwrap(finished)
        let prepared = try await VideoProcessor.prepareRecorded(at: url)
        XCTAssertEqual(prepared.fileURL, url, "Sent as it is, not compressed again")
        XCTAssertGreaterThan(prepared.sizeBytes, 0)
        XCTAssertEqual(prepared.durationSeconds, 1, accuracy: 0.1)
        XCTAssertEqual(prepared.width, 180)
        XCTAssertEqual(prepared.height, 320)
        XCTAssertNotNil(prepared.poster)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        CameraCapture.quickVideo(url).removeFile()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testFramesAreScaledDownTo480p() {
        func size(_ width: Int, _ height: Int) -> [Int] {
            let size = VideoMessageWriter.outputSize(width: width, height: height)
            return [size.width, size.height]
        }
        XCTAssertEqual(size(720, 1280), [480, 854])
        XCTAssertEqual(size(1280, 720), [854, 480])
        XCTAssertEqual(size(1080, 1920), [480, 854])
        XCTAssertEqual(size(480, 640), [480, 640])
        XCTAssertEqual(size(180, 320), [180, 320])
    }

    /// A full clip with sound and a picture that is hard to compress.
    func testFullClipIsSmallAndStreamable() async throws {
        let writer = VideoMessageWriter(hasSound: true)
        for index in 0..<150 {
            let time = 100 + Double(index) / 30
            let frame = try makeFrame(width: 720, height: 1280, time: time, movingDetail: index)
            guard case .recording = writer.appendVideo(frame) else { return XCTFail("Frame \(index)") }
            writer.appendAudio(try makeSound(time: time, seconds: 1.0 / 30))
            try await Task.sleep(for: .milliseconds(25))
        }
        let finished = await finish(writer)
        let url = try XCTUnwrap(finished)
        defer { CameraCapture.quickVideo(url).removeFile() }

        let prepared = try await VideoProcessor.prepareRecorded(at: url)
        print("Quick video: \(prepared.sizeBytes) bytes, \(prepared.durationSeconds) s")
        XCTAssertEqual(prepared.width, 480)
        XCTAssertEqual(prepared.height, 854)
        XCTAssertEqual(prepared.durationSeconds, 5, accuracy: 0.2)
        XCTAssertLessThan(prepared.sizeBytes, 1_000_000)
        let sound = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        XCTAssertEqual(sound.count, 1)

        // The index comes before the media, so playback can start during the download.
        let data = try Data(contentsOf: url)
        let index = try XCTUnwrap(data.range(of: Data("moov".utf8)))
        let media = try XCTUnwrap(data.range(of: Data("mdat".utf8)))
        XCTAssertLessThan(index.lowerBound, media.lowerBound)
    }

    func testCancelledClipLeavesNoFile() async throws {
        let writer = VideoMessageWriter(hasSound: false)
        XCTAssertEqual(writer.appendVideo(try makeFrame(width: 180, height: 320, time: 1)), .recording(0))
        writer.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: writer.url.path))
        let url = await finish(writer)
        XCTAssertNil(url)
    }

    func testNothingRecordedGivesNoClip() async {
        let url = await finish(VideoMessageWriter(hasSound: false))
        XCTAssertNil(url)
    }

    private func finish(_ writer: VideoMessageWriter) async -> URL? {
        await withCheckedContinuation { continuation in
            writer.finish { continuation.resume(returning: $0) }
        }
    }

    private func makeFrame(width: Int, height: Int, time: Double, movingDetail: Int? = nil) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels
        )
        let buffer = try XCTUnwrap(pixels)
        if let movingDetail { draw(movingDetail, in: buffer) }
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format),
            sampleTiming: &timing, sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }

    /// Blocks of random brightness that move and change a little with every frame.
    private func draw(_ step: Int, in buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<CVPixelBufferGetHeightOfPlane(buffer, 0) {
            let row = luma.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<stride {
                let block = ((x + step * 4) / 16) &* 73 &+ (y / 16) &* 151
                row[x] = UInt8(40 + (block &* block) % 160 + (x &* 7 &+ y &* 13 &+ step &* 5) % 12)
            }
        }
        memset(chroma, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1))
    }

    /// A 440 Hz tone at 48 kHz, like a microphone's buffers.
    private func makeSound(time: Double, seconds: Double) throws -> CMSampleBuffer {
        let rate = 48_000.0
        let samples = (0..<Int(rate * seconds)).map {
            Int16(8_000 * sin(2 * .pi * 440 * (time + Double($0) / rate)))
        }
        var layout = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
            mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &layout, layoutSize: 0, layout: nil, magicCookieSize: 0,
            magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let byteCount = samples.count * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: byteCount, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        let bytes = try XCTUnwrap(block)
        samples.withUnsafeBytes {
            _ = CMBlockBufferReplaceDataBytes(
                with: $0.baseAddress!, blockBuffer: bytes, offsetIntoDestination: 0, dataLength: byteCount
            )
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: bytes, formatDescription: try XCTUnwrap(format),
            sampleCount: samples.count,
            presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }
}
