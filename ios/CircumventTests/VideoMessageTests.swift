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

    func testClipStopsAtLimitAndKeepsItsShapeWhenTheCameraIsSwitched() async throws {
        let writer = VideoMessageWriter(audioSettings: nil, maxDuration: 1)
        var results: [VideoMessageWriter.VideoResult] = []
        for index in 0..<40 {
            // The second camera delivers frames of another shape, after a pause.
            let isSecond = index >= 15
            let frame = try makeFrame(
                width: isSecond ? 320 : 180, height: isSecond ? 180 : 320,
                time: 100 + Double(index) / 30 + (isSecond ? 0.2 : 0)
            )
            results.append(writer.appendVideo(frame))
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(results.first, .recording(0))
        XCTAssertFalse(results.contains(.failed))
        XCTAssertEqual(results.last, .reachedLimit)

        let finished = await finish(writer)
        let url = try XCTUnwrap(finished)
        // Through the same step as every other video that is sent.
        let prepared = try await VideoProcessor.prepareUpload(from: url)
        XCTAssertEqual(prepared.durationSeconds, 1, accuracy: 0.1)
        XCTAssertLessThan(try XCTUnwrap(prepared.width), try XCTUnwrap(prepared.height))
        XCTAssertNotNil(prepared.poster)
        VideoProcessor.removeTemporaryFile(prepared.fileURL)

        CameraCapture.video(url).removeFile()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCancelledClipLeavesNoFile() async throws {
        let writer = VideoMessageWriter(audioSettings: nil)
        XCTAssertEqual(writer.appendVideo(try makeFrame(width: 180, height: 320, time: 1)), .recording(0))
        writer.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: writer.url.path))
        let url = await finish(writer)
        XCTAssertNil(url)
    }

    func testNothingRecordedGivesNoClip() async {
        let url = await finish(VideoMessageWriter(audioSettings: nil))
        XCTAssertNil(url)
    }

    private func finish(_ writer: VideoMessageWriter) async -> URL? {
        await withCheckedContinuation { continuation in
            writer.finish { continuation.resume(returning: $0) }
        }
    }

    private func makeFrame(width: Int, height: Int, time: Double) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels
        )
        let buffer = try XCTUnwrap(pixels)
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
}
