import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Circumvent

final class M3MediaTests: XCTestCase {
    // MARK: - Paths

    func testStoragePathsFollowRulesLayout() {
        XCTAssertEqual(
            MediaPaths.objectPath(chatId: "alice_bob", senderId: "alice", objectId: "m1", kind: .image),
            "chats/alice_bob/media/alice/m1.jpg"
        )
        XCTAssertEqual(
            MediaPaths.objectPath(chatId: "g1", senderId: "bob", objectId: "m2", kind: .video),
            "chats/g1/media/bob/m2.mp4"
        )
        XCTAssertEqual(
            MediaPaths.thumbnailPath(chatId: "g1", senderId: "bob", objectId: "m2"),
            "chats/g1/media/bob/m2_thumb.jpg"
        )
        XCTAssertEqual(MediaPaths.contentType(for: .image), "image/jpeg")
        XCTAssertEqual(MediaPaths.contentType(for: .video), "video/mp4")
        XCTAssertEqual(MediaKind.image.messageType, .image)
        XCTAssertEqual(MediaKind.video.messageType, .video)
    }

    func testObjectIdValidationMatchesStorageRules() {
        XCTAssertTrue(MediaPaths.isValidObjectId("AbC123_-xyz"))
        XCTAssertTrue(MediaPaths.isValidObjectId(String(repeating: "a", count: 128)))
        XCTAssertFalse(MediaPaths.isValidObjectId(""))
        XCTAssertFalse(MediaPaths.isValidObjectId("a/b"))
        XCTAssertFalse(MediaPaths.isValidObjectId("a.b"))
        XCTAssertFalse(MediaPaths.isValidObjectId(String(repeating: "a", count: 129)))
    }

    // MARK: - Size caps

    func testSizeCapsMatchRules() throws {
        XCTAssertEqual(MediaLimits.maxBytes(for: .image), 15 * 1024 * 1024)
        XCTAssertEqual(MediaLimits.maxBytes(for: .video), 50 * 1024 * 1024)

        XCTAssertNoThrow(try MediaLimits.validate(byteCount: 15 * 1024 * 1024 - 1, kind: .image))
        XCTAssertNoThrow(try MediaLimits.validate(byteCount: 50 * 1024 * 1024 - 1, kind: .video))
        XCTAssertThrowsError(try MediaLimits.validate(byteCount: 15 * 1024 * 1024, kind: .image)) { error in
            XCTAssertEqual(error as? MediaError, .tooLarge(.image))
        }
        XCTAssertThrowsError(try MediaLimits.validate(byteCount: 50 * 1024 * 1024, kind: .video)) { error in
            XCTAssertEqual(error as? MediaError, .tooLarge(.video))
        }
        XCTAssertThrowsError(try MediaLimits.validate(byteCount: 0, kind: .image)) { error in
            XCTAssertEqual(error as? MediaError, .empty)
        }
    }

    func testTooLargeErrorsAreClear() {
        XCTAssertEqual(
            MediaError.tooLarge(.image).errorDescription,
            "This photo is too large to send (max 15 MB)."
        )
        XCTAssertEqual(
            MediaError.tooLarge(.video).errorDescription,
            "This video is too large to send (max 50 MB). Try a shorter clip."
        )
    }

    // MARK: - Sizing

    func testScaledSizeKeepsAspectAndNeverUpscales() {
        XCTAssertEqual(ImageSizing.scaledSize(for: CGSize(width: 4032, height: 3024), maxPixel: 2048), CGSize(width: 2048, height: 1536))
        XCTAssertEqual(ImageSizing.scaledSize(for: CGSize(width: 3024, height: 4032), maxPixel: 2048), CGSize(width: 1536, height: 2048))
        XCTAssertEqual(ImageSizing.scaledSize(for: CGSize(width: 800, height: 600), maxPixel: 2048), CGSize(width: 800, height: 600))
        XCTAssertEqual(ImageSizing.scaledSize(for: CGSize(width: 0, height: 0), maxPixel: 2048), .zero)
    }

    func testBubbleSizeFitsBox() {
        XCTAssertEqual(ImageSizing.bubbleSize(width: 2048, height: 1536), CGSize(width: 240, height: 180))
        XCTAssertEqual(ImageSizing.bubbleSize(width: 1536, height: 2048), CGSize(width: 240, height: 320))
        XCTAssertEqual(ImageSizing.bubbleSize(width: 1000, height: 4000), CGSize(width: 80, height: 320))
        XCTAssertEqual(ImageSizing.bubbleSize(width: nil, height: nil), CGSize(width: 240, height: 240))
        XCTAssertEqual(ImageSizing.bubbleSize(width: 0, height: 10), CGSize(width: 240, height: 240))
    }

    func testDurationLabel() {
        XCTAssertEqual(MediaDuration.label(seconds: 0), "0:00")
        XCTAssertEqual(MediaDuration.label(seconds: 7.4), "0:07")
        XCTAssertEqual(MediaDuration.label(seconds: 65), "1:05")
        XCTAssertEqual(MediaDuration.label(seconds: 3600), "60:00")
        XCTAssertEqual(MediaDuration.label(seconds: -3), "0:00")
    }

    // MARK: - Image compression

    func testImageProcessorDownscalesToJPEG() throws {
        let png = try Self.encodedImage(width: 4000, height: 3000, type: .png)
        let prepared = try ImageProcessor.prepareUpload(from: png)

        XCTAssertEqual(prepared.full.pixelSize, CGSize(width: 2048, height: 1536))
        XCTAssertEqual(prepared.thumbnail.pixelSize, CGSize(width: 480, height: 360))
        XCTAssertTrue(Self.isJPEG(prepared.full.data))
        XCTAssertTrue(Self.isJPEG(prepared.thumbnail.data))
        XCTAssertLessThan(prepared.full.data.count, MediaLimits.maxBytes(for: .image))
        XCTAssertLessThan(prepared.thumbnail.data.count, prepared.full.data.count)
    }

    func testImageProcessorConvertsHEICToJPEG() throws {
        guard let heic = try? Self.encodedImage(width: 1200, height: 900, type: .heic) else {
            throw XCTSkip("HEIC encoding is not available on this runtime")
        }
        let prepared = try ImageProcessor.prepareUpload(from: heic)
        XCTAssertTrue(Self.isJPEG(prepared.full.data))
        XCTAssertEqual(prepared.full.pixelSize, CGSize(width: 1200, height: 900))
    }

    func testImageProcessorRejectsGarbage() {
        XCTAssertThrowsError(try ImageProcessor.prepareUpload(from: Data("not an image".utf8))) { error in
            XCTAssertEqual(error as? MediaError, .unreadable)
        }
    }

    // MARK: - Firestore payload and mapping

    func testMediaMessageFieldsMatchRules() {
        let draft = MediaMessageDraft(
            chatId: "alice_bob",
            senderId: "alice",
            objectId: "m1",
            kind: .video,
            width: 1280,
            height: 720,
            durationSeconds: 12.5,
            sizeBytes: 9_000_000,
            hasThumbnail: true
        )
        let fields = draft.messageFields()
        XCTAssertEqual(fields["senderId"] as? String, "alice")
        XCTAssertEqual(fields["type"] as? String, "video")
        XCTAssertEqual(fields["mediaPath"] as? String, "chats/alice_bob/media/alice/m1.mp4")
        XCTAssertEqual(fields["thumbnailPath"] as? String, "chats/alice_bob/media/alice/m1_thumb.jpg")
        XCTAssertEqual(fields["contentType"] as? String, "video/mp4")
        XCTAssertEqual(fields["width"] as? Int, 1280)
        XCTAssertEqual(fields["height"] as? Int, 720)
        XCTAssertEqual(fields["durationSeconds"] as? Double, 12.5)
        XCTAssertEqual(fields["sizeBytes"] as? Int, 9_000_000)
        XCTAssertNil(fields["text"])
        XCTAssertEqual(draft.chatPreview, "Video")

        let image = MediaMessageDraft(
            chatId: "c", senderId: "a", objectId: "m2", kind: .image,
            width: 10, height: 10, durationSeconds: 4, sizeBytes: 100, hasThumbnail: false
        )
        let imageFields = image.messageFields()
        XCTAssertNil(imageFields["thumbnailPath"])
        XCTAssertNil(imageFields["durationSeconds"], "duration is video-only in the rules")
        XCTAssertEqual(image.chatPreview, "Photo")
    }

    func testMediaMessageMapping() {
        let created = Date(timeIntervalSince1970: 40)
        let message = FirestoreMapper.message(id: "m1", chatId: "c1", data: [
            "senderId": "alice",
            "type": "video",
            "mediaPath": "chats/c1/media/alice/m1.mp4",
            "thumbnailPath": "chats/c1/media/alice/m1_thumb.jpg",
            "contentType": "video/mp4",
            "width": NSNumber(value: 1280),
            "height": NSNumber(value: 720),
            "durationSeconds": NSNumber(value: 12.5),
            "sizeBytes": NSNumber(value: 9_000_000),
            "createdAt": created
        ])
        XCTAssertEqual(message?.type, .video)
        XCTAssertEqual(message?.mediaPath, "chats/c1/media/alice/m1.mp4")
        XCTAssertEqual(message?.thumbnailPath, "chats/c1/media/alice/m1_thumb.jpg")
        XCTAssertEqual(message?.width, 1280)
        XCTAssertEqual(message?.height, 720)
        XCTAssertEqual(message?.durationSeconds, 12.5)
        XCTAssertEqual(message?.sizeBytes, 9_000_000)
        XCTAssertEqual(message?.contentType, "video/mp4")
        XCTAssertEqual(message.map(MessageHelpers.previewText(for:)), "Video")
        XCTAssertEqual(message?.previewImagePath, "chats/c1/media/alice/m1_thumb.jpg")

        let legacy = FirestoreMapper.message(id: "m2", chatId: "c1", data: [
            "senderId": "alice",
            "type": "image",
            "mediaPath": "chats/c1/media/alice/m2.jpg",
            "createdAt": created
        ])
        XCTAssertNil(legacy?.thumbnailPath)
        XCTAssertNil(legacy?.width)
        XCTAssertEqual(legacy?.previewImagePath, "chats/c1/media/alice/m2.jpg", "images fall back to the full object")

        let videoWithoutPoster = FirestoreMapper.message(id: "m3", chatId: "c1", data: [
            "senderId": "alice",
            "type": "video",
            "mediaPath": "chats/c1/media/alice/m3.mp4",
            "createdAt": created
        ])
        XCTAssertNil(videoWithoutPoster?.previewImagePath, "never try to render an MP4 as an image")
    }

    // MARK: - Outbox

    func testOutboxLifecycle() {
        var outbox = MediaOutboxState()
        let item = PendingMedia(id: "m1", chatId: "c1", kind: .image, createdAt: Date(timeIntervalSince1970: 1))
        outbox.enqueue(item)
        outbox.enqueue(PendingMedia(id: "m2", chatId: "c2", kind: .video, createdAt: Date(timeIntervalSince1970: 2)))
        XCTAssertEqual(outbox.items(for: "c1").map(\.id), ["m1"])
        XCTAssertEqual(outbox.items(for: "c1").first?.phase, .preparing)

        outbox.setPhase(.uploading(0.4), for: "m1")
        XCTAssertEqual(outbox.items(for: "c1").first?.phase, .uploading(0.4))
        XCTAssertEqual(outbox.items(for: "c1").first?.progress ?? 0, 0.4, accuracy: 0.0001)

        outbox.setPhase(.failed("Network down"), for: "m1")
        XCTAssertEqual(outbox.items(for: "c1").first?.isFailed, true)
        XCTAssertEqual(outbox.items(for: "c1").first?.failureMessage, "Network down")

        // A failed item stays until the user retries or discards it.
        outbox.reconcile(chatId: "c1", deliveredIds: [])
        XCTAssertEqual(outbox.items(for: "c1").count, 1)

        outbox.setPhase(.uploading(0), for: "m1")
        outbox.reconcile(chatId: "c1", deliveredIds: ["m1"])
        XCTAssertTrue(outbox.items(for: "c1").isEmpty)
        XCTAssertEqual(outbox.items(for: "c2").count, 1, "reconcile only touches its own chat")

        outbox.remove(id: "m2")
        XCTAssertTrue(outbox.items.isEmpty)
    }

    func testOutboxIgnoresDuplicatesAndUnknownIds() {
        var outbox = MediaOutboxState()
        let item = PendingMedia(id: "m1", chatId: "c1", kind: .image, createdAt: Date())
        outbox.enqueue(item)
        outbox.enqueue(item)
        XCTAssertEqual(outbox.items.count, 1)
        outbox.setPhase(.sending, for: "nope")
        outbox.remove(id: "nope")
        XCTAssertEqual(outbox.items.count, 1)
    }

    func testUploadProgressWeighting() {
        XCTAssertEqual(UploadProgress.combined(thumbnail: 0, main: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(UploadProgress.combined(thumbnail: 1, main: 0), 0.1, accuracy: 0.0001)
        XCTAssertEqual(UploadProgress.combined(thumbnail: 1, main: 0.5), 0.55, accuracy: 0.0001)
        XCTAssertEqual(UploadProgress.combined(thumbnail: 1, main: 1), 1, accuracy: 0.0001)
        XCTAssertEqual(UploadProgress.combined(thumbnail: 2, main: -1), 0.1, accuracy: 0.0001)
    }

    // MARK: - Helpers

    private static func encodedImage(width: Int, height: Int, type: UTType) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MediaError.unreadable
        }
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.9, green: 0.8, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        guard let image = context.makeImage() else { throw MediaError.unreadable }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw MediaError.unreadable
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw MediaError.unreadable }
        return output as Data
    }

    private static func isJPEG(_ data: Data) -> Bool {
        data.count > 3 && data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xD8
    }
}
