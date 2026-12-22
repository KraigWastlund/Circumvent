import AVFoundation
import UIKit
import XCTest
@testable import Circumvent

final class CameraCaptureTests: XCTestCase {
    func testPhotoResultBecomesPhotoAndPreparesUpright() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let landscape = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).image {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        // Portrait shots arrive as landscape pixels plus an orientation.
        let shot = UIImage(cgImage: try XCTUnwrap(landscape.cgImage), scale: 1, orientation: .right)

        let capture = try XCTUnwrap(CameraCapture.from([.originalImage: shot]))
        XCTAssertEqual(capture.kind, .image)
        guard case .photo(let image) = capture else { return XCTFail("Expected a photo") }
        let prepared = try ImageProcessor.prepareUpload(from: image)
        XCTAssertEqual(prepared.full.pixelSize, CGSize(width: 300, height: 400))
    }

    func testVideoResultIsMovedToOwnedFileAndRemoved() throws {
        let original = FileManager.default.temporaryDirectory
            .appendingPathComponent("camera-test-\(UUID().uuidString).MOV")
        let bytes = Data("movie".utf8)
        try bytes.write(to: original)

        let capture = try XCTUnwrap(CameraCapture.from([.mediaURL: original]))
        XCTAssertEqual(capture.kind, .video)
        guard case .video(let owned) = capture else { return XCTFail("Expected a video") }
        XCTAssertNotEqual(owned, original)
        XCTAssertEqual(owned.pathExtension, "MOV")
        XCTAssertEqual(try Data(contentsOf: owned), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))

        capture.removeFile()
        XCTAssertFalse(FileManager.default.fileExists(atPath: owned.path))
    }

    func testUnreadableResults() {
        XCTAssertNil(CameraCapture.from([:]))
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).mov")
        XCTAssertNil(CameraCapture.from([.mediaURL: missing]))
    }

    func testPermissionMapping() {
        XCTAssertEqual(CameraPermission(.authorized), .granted)
        XCTAssertEqual(CameraPermission(.notDetermined), .undetermined)
        XCTAssertEqual(CameraPermission(.denied), .denied)
        XCTAssertEqual(CameraPermission(.restricted), .denied)
    }

    func testPermissionTextNamesYakYakAndCoversMessages() throws {
        let camera = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String)
        XCTAssertTrue(camera.contains("Yak Yak"))
        XCTAssertTrue(camera.contains("videos"))
        let microphone = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String)
        XCTAssertTrue(microphone.contains("Yak Yak"))
        XCTAssertTrue(microphone.contains("videos"))
    }
}
