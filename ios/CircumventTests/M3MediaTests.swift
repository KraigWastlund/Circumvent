import XCTest
import PhotosUI
import SwiftUI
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

    // MARK: - Pasted GIFs (#146)

    private static func gif(frames: Int, width: Int = 60, height: Int = 40) throws -> Data {
        let still = try encodedImage(width: width, height: height, type: .png)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(still as CFData, nil))
        let frame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, frames, nil)
        )
        for _ in 0..<frames { CGImageDestinationAddImage(destination, frame, nil) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testPastedAnimatedGifKeepsItsFrames() throws {
        let gif = try Self.gif(frames: 3)
        let prepared = try ImageProcessor.preparePasted(from: gif)
        XCTAssertTrue(prepared.isGif)
        XCTAssertEqual(prepared.full, ProcessedImage(data: gif, pixelSize: CGSize(width: 60, height: 40)))
        XCTAssertTrue(Self.isJPEG(prepared.thumbnail.data))
    }

    func testOtherPastedPhotosAreStillJPEGs() throws {
        for data in [
            try Self.gif(frames: 1),
            try Self.gif(frames: 2, width: 2100, height: 10),
            try Self.encodedImage(width: 60, height: 40, type: .png)
        ] {
            let prepared = try ImageProcessor.preparePasted(from: data)
            XCTAssertFalse(prepared.isGif)
            XCTAssertTrue(Self.isJPEG(prepared.full.data))
        }
    }

    func testGifMessageMatchesRulesAndIsPlayed() throws {
        let draft = MediaMessageDraft(
            chatId: "c", senderId: "a", objectId: "m", kind: .image, width: 60, height: 40,
            durationSeconds: nil, sizeBytes: 100, hasThumbnail: true, isGif: true
        )
        var fields = draft.messageFields()
        XCTAssertEqual(fields["type"] as? String, "image")
        XCTAssertEqual(fields["mediaPath"] as? String, "chats/c/media/a/m.gif")
        XCTAssertEqual(fields["thumbnailPath"] as? String, "chats/c/media/a/m_thumb.jpg")
        XCTAssertEqual(fields["contentType"] as? String, "image/gif")

        fields["createdAt"] = Date()
        let message = try XCTUnwrap(FirestoreMapper.message(id: "m", chatId: "c", data: fields))
        XCTAssertEqual(message.gifMediaPath, "chats/c/media/a/m.gif")
        XCTAssertEqual(message.previewImagePath, "chats/c/media/a/m_thumb.jpg")
        XCTAssertEqual(MediaViewerTarget(message: message)?.fileExtension, "gif")

        fields["mediaPath"] = "chats/c/media/a/m.jpg"
        let photo = try XCTUnwrap(FirestoreMapper.message(id: "m", chatId: "c", data: fields))
        XCTAssertNil(photo.gifMediaPath)
        XCTAssertEqual(MediaViewerTarget(message: photo)?.fileExtension, "jpg")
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

    func testPendingRowGivesWayToItsArrivedMessage() {
        for kind in [MediaKind.image, .video, .audio] {
            var outbox = MediaOutboxState()
            outbox.enqueue(PendingMedia(id: "a", chatId: "c1", kind: kind, createdAt: Date(timeIntervalSince1970: 1)))
            outbox.enqueue(PendingMedia(id: "b", chatId: "c1", kind: kind, createdAt: Date(timeIntervalSince1970: 2)))
            let arrived = Message(id: "a", chatId: "c1", senderId: "alice", type: .image, createdAt: Date())
            XCTAssertEqual(outbox.items(for: "c1", excluding: []).map(\.id), ["a", "b"])
            // Even before `reconcile`, so the two never show together.
            XCTAssertEqual(outbox.items(for: "c1", excluding: [arrived]).map(\.id), ["b"])
            // A shared row id makes SwiftUI keep the pending row on screen.
            XCTAssertNotEqual(outbox.item(id: "a")?.rowId, arrived.id)
        }
    }

    func testDeliveredMediaStopsShowingSendingBeforeTheListenerCatchesUp() {
        let chat = Chat(
            id: "c1", memberIds: ["alice", "bob"], createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 1)
        )
        for type in [MessageType.text, .audio, .video, .image] {
            // What the listener keeps reporting until it catches up.
            let reported = ["a", "b"].enumerated().map { index, id in
                Message(id: id, chatId: "c1", senderId: "alice", type: type,
                        createdAt: Date(timeIntervalSince1970: Double(10 + index)), isSending: true)
            }
            func statuses(_ messages: [Message]) -> [String?] {
                messages.map {
                    ReadReceiptLogic.statusText(for: $0, messages: messages, chat: chat, currentUid: "alice", names: [:])
                }
            }
            var outbox = MediaOutboxState()
            XCTAssertEqual(outbox.confirmingDelivered(reported), reported)

            outbox.markDelivered(id: "a")
            XCTAssertEqual(statuses(outbox.confirmingDelivered(reported)), ["Delivered", "Sending…"])

            outbox.markDelivered(id: "b")
            let confirmed = outbox.confirmingDelivered(reported)
            XCTAssertEqual(statuses(confirmed), [nil, "Delivered"])
            // Same rows in the same order: nothing to duplicate or scroll.
            XCTAssertEqual(confirmed.map(\.id), reported.map(\.id))
        }
    }

    @MainActor
    func testSendingMessagesAreAskedAboutUntilTheServerHasThem() async {
        var asked: [String: Int] = [:]
        var delivered: [String] = []
        let bothDelivered = expectation(description: "both delivered")
        bothDelivered.expectedFulfillmentCount = 2
        let watch = DeliveryWatch(delays: [0.01, 0.02]) { id, chatId in
            XCTAssertEqual(chatId, "c1")
            asked[id, default: 0] += 1
            // More questions than there are delays: the last delay repeats.
            return id == "text" || asked[id] == 5
        } onDelivered: { id in
            delivered.append(id)
            bothDelivered.fulfill()
        }
        watch.update(chatId: "c1", sendingIds: ["text", "offline"])
        // Another snapshot doesn't start over.
        watch.update(chatId: "c1", sendingIds: ["text", "offline"])
        await fulfillment(of: [bothDelivered], timeout: 5)
        XCTAssertEqual(delivered, ["text", "offline"])
        XCTAssertEqual(asked, ["text": 1, "offline": 5])
    }

    @MainActor
    func testMessagesThatNoLongerShowSendingAreNotAskedAbout() async throws {
        var asked: Set<String> = []
        let stillAsked = expectation(description: "the other chat is still asked about")
        let watch = DeliveryWatch(delays: [0.05]) { id, _ in
            asked.insert(id)
            return true
        } onDelivered: { _ in
            stillAsked.fulfill()
        }
        watch.update(chatId: "c1", sendingIds: ["confirmed"])
        watch.update(chatId: "c2", sendingIds: ["other"])
        watch.update(chatId: "c1", sendingIds: [])
        await fulfillment(of: [stillAsked], timeout: 5)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(asked, ["other"])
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

    // MARK: - Photos in the message box

    private func outboxWithText(after mediaIds: [String]) -> MediaOutboxState {
        var outbox = MediaOutboxState()
        for (index, id) in mediaIds.enumerated() {
            outbox.enqueue(PendingMedia(
                id: id, chatId: "c1", kind: .image, createdAt: Date(timeIntervalSince1970: Double(index))
            ))
        }
        var item = PendingMedia(id: "text", chatId: "c1", kind: .image, createdAt: Date(timeIntervalSince1970: 100))
        item.text = PendingText(text: RichText("Hello"))
        outbox.enqueue(item, after: Set(mediaIds))
        return outbox
    }

    func testTextGoesOutAfterAllItsPhotos() {
        var outbox = outboxWithText(after: ["a", "b"])
        XCTAssertEqual(outbox.items(for: "c1").map(\.id), ["a", "b", "text"])
        XCTAssertEqual(outbox.item(id: "text")?.phase, .waiting)
        XCTAssertNil(outbox.settle(mediaId: "other", wasSent: true))
        XCTAssertNil(outbox.settle(mediaId: "b", wasSent: true))
        XCTAssertNil(outbox.settle(mediaId: "b", wasSent: true), "each photo counts once")
        XCTAssertEqual(outbox.item(id: "text")?.phase, .waiting)
        XCTAssertEqual(outbox.settle(mediaId: "a", wasSent: true), "text")
        XCTAssertNil(outbox.settle(mediaId: "a", wasSent: true), "it goes out once")
    }

    func testTextGoesOutWhenOnlySomePhotosAreDiscarded() {
        var outbox = outboxWithText(after: ["a", "b"])
        XCTAssertNil(outbox.settle(mediaId: "a", wasSent: true))
        XCTAssertEqual(outbox.settle(mediaId: "b", wasSent: false), "text")
    }

    func testTextAsksWhenNoneOfItsPhotosWereSent() {
        var outbox = outboxWithText(after: ["a"])
        XCTAssertNil(outbox.settle(mediaId: "a", wasSent: false))
        XCTAssertEqual(outbox.item(id: "text")?.isFailed, true)
        XCTAssertEqual(outbox.item(id: "text")?.canRetry, true)
    }

    func testSigningOutForgetsWaitingText() {
        var outbox = outboxWithText(after: ["a", "b"])
        _ = outbox.settle(mediaId: "a", wasSent: true)
        outbox.removeAll()
        XCTAssertNil(outbox.settle(mediaId: "b", wasSent: false))
        XCTAssertTrue(outbox.items.isEmpty)
    }

    @MainActor
    func testPickedPhotosWaitInTheirChat() throws {
        let outbox = MediaOutbox()
        let items = (0..<8).map { PhotosPickerItem(itemIdentifier: "photo\($0)") }
        outbox.stage(items, chatId: "c1")
        outbox.stage([items[0]], chatId: "c2")
        XCTAssertEqual(outbox.staged(in: "c1").map(\.item), items)
        XCTAssertEqual(outbox.roomToStage(in: "c1"), 2)
        XCTAssertTrue(outbox.state.items.isEmpty, "nothing is sent yet")

        outbox.stage(items, chatId: "c1")
        XCTAssertEqual(outbox.staged(in: "c1").count, MediaLimits.maxPicked)
        XCTAssertEqual(outbox.roomToStage(in: "c1"), 0)

        outbox.unstage(try XCTUnwrap(outbox.staged(in: "c1").first).id)
        XCTAssertEqual(outbox.staged(in: "c1").first?.item, items[1])
        outbox.unstageAll(chatId: "c1")
        XCTAssertTrue(outbox.staged(in: "c1").isEmpty)
        XCTAssertEqual(outbox.staged(in: "c2").count, 1)
        outbox.discardAll()
        XCTAssertTrue(outbox.staged.isEmpty)
    }

    func testPickedPhotoThumbnail() throws {
        let photo = try Self.encodedImage(width: 1200, height: 600, type: .jpeg)
        let thumbnail = try XCTUnwrap(ImageProcessor.pickedThumbnail(from: photo))
        XCTAssertEqual(thumbnail.size, CGSize(width: 480, height: 240))
        XCTAssertNil(ImageProcessor.pickedThumbnail(from: Data([1, 2, 3])))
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

final class VoiceMessageTests: XCTestCase {
    private func voice(_ id: String, from sender: String, at seconds: TimeInterval = 0, deleted: Bool = false) -> Message {
        Message(
            id: id,
            chatId: "c1",
            senderId: sender,
            type: .audio,
            mediaPath: deleted ? nil : "chats/c1/media/\(sender)/\(id).m4a",
            durationSeconds: deleted ? nil : 4,
            createdAt: Date(timeIntervalSince1970: seconds),
            isDeleted: deleted
        )
    }

    private func text(_ id: String, from sender: String, at seconds: TimeInterval = 0) -> Message {
        Message(id: id, chatId: "c1", senderId: sender, type: .text, text: "hi", createdAt: Date(timeIntervalSince1970: seconds))
    }

    func testAudioKindPathsAndPreview() {
        XCTAssertEqual(
            MediaPaths.objectPath(chatId: "c1", senderId: "alice", objectId: "a1", kind: .audio),
            "chats/c1/media/alice/a1.m4a"
        )
        XCTAssertEqual(MediaPaths.contentType(for: .audio), "audio/mp4")
        XCTAssertEqual(MediaKind.audio.messageType, .audio)
        XCTAssertEqual(MediaKind.audio.previewText, "Voice message")
        XCTAssertThrowsError(try MediaLimits.validate(byteCount: VoiceLimits.maxBytes, kind: .audio))
        XCTAssertNoThrow(try MediaLimits.validate(byteCount: VoiceLimits.maxBytes - 1, kind: .audio))
    }

    func testAudioDraftFields() {
        let draft = MediaMessageDraft(
            chatId: "c1", senderId: "alice", objectId: "a1", kind: .audio,
            width: nil, height: nil, durationSeconds: 7.5, sizeBytes: 30_000,
            hasThumbnail: false, waveform: [0, 0.5, 1]
        )
        let fields = draft.messageFields()
        XCTAssertEqual(fields["type"] as? String, "audio")
        XCTAssertEqual(fields["mediaPath"] as? String, "chats/c1/media/alice/a1.m4a")
        XCTAssertEqual(fields["contentType"] as? String, "audio/mp4")
        XCTAssertEqual(fields["durationSeconds"] as? Double, 7.5)
        XCTAssertEqual(fields["waveform"] as? String, "08f")
        XCTAssertNil(fields["thumbnailPath"])
        XCTAssertNil(fields["width"])
        XCTAssertEqual(draft.chatPreview, "Voice message")
    }

    func testWaveformEncodeDecodeAndDownsample() {
        XCTAssertEqual(VoiceWaveform.encode([0, 1, 0.5, 2, -1]), "0f8f0")
        XCTAssertEqual(VoiceWaveform.decode("0f")!, [0, 1])
        XCTAssertNil(VoiceWaveform.decode("zz"))
        XCTAssertNil(VoiceWaveform.decode(""))
        XCTAssertNil(VoiceWaveform.decode(String(repeating: "a", count: 129)))
        let levels = (0..<480).map { Float($0 % 10) / 9 }
        let bars = VoiceWaveform.downsample(levels, to: 48)
        XCTAssertEqual(bars.count, 48)
        XCTAssertTrue(bars.allSatisfy { $0 == 1 })
        XCTAssertEqual(VoiceWaveform.downsample([0.2, 0.4], to: 48), [0.2, 0.4])
        XCTAssertEqual(VoiceWaveform.level(fromDecibels: 0), 1)
        XCTAssertEqual(VoiceWaveform.level(fromDecibels: -160), 0)
        XCTAssertEqual(VoiceWaveform.resample([], to: 3), [0, 0, 0])
    }

    func testMapperReadsAudioAndTombstoneDropsIt() {
        let live = FirestoreMapper.message(id: "a1", chatId: "c1", data: [
            "senderId": "alice", "type": "audio", "createdAt": Date(),
            "mediaPath": "chats/c1/media/alice/a1.m4a", "durationSeconds": 3.5, "waveform": "0f"
        ])
        XCTAssertEqual(live?.isVoice, true)
        XCTAssertEqual(live?.waveform, [0, 1])
        XCTAssertEqual(live?.durationSeconds, 3.5)
        let dead = FirestoreMapper.message(id: "a1", chatId: "c1", data: [
            "senderId": "alice", "type": "audio", "createdAt": Date(), "deleted": true, "waveform": "0f"
        ])
        XCTAssertEqual(dead?.isVoice, false)
        XCTAssertNil(dead?.waveform)
        XCTAssertNil(dead?.mediaPath)
    }

    func testUnplayedSkipsOwnPlayedDeletedAndText() {
        let messages = [
            voice("v1", from: "bob"),
            text("t1", from: "bob"),
            voice("v2", from: "alice"),
            voice("v3", from: "bob", deleted: true),
            voice("v4", from: "bob"),
            voice("v5", from: "bob")
        ]
        let unplayed = messages.filter { VoiceQueue.isUnplayed($0, currentUid: "alice", playedIds: ["v1"]) }
        XCTAssertEqual(unplayed.map(\.id), ["v4", "v5"])
    }

    func testNewArrivalsOnlyIncludesFreshIncomingVoice() {
        let opened = Date(timeIntervalSince1970: 1000)
        let old = [voice("v1", from: "bob", at: 900)]
        let new = old + [
            voice("v2", from: "bob", at: 980),   // history from before opening
            voice("v3", from: "alice", at: 1005), // own
            text("t1", from: "bob", at: 1006),
            voice("v4", from: "bob", at: 1007)
        ]
        let arrivals = VoiceQueue.newArrivals(old: old, new: new, openedAt: opened, currentUid: "alice", playedIds: [])
        XCTAssertEqual(arrivals.map(\.id), ["v4"])
    }

    func testRateCycle() {
        XCTAssertEqual(VoicePlaybackRate.normal.next, .fast)
        XCTAssertEqual(VoicePlaybackRate.fast.next, .fastest)
        XCTAssertEqual(VoicePlaybackRate.fastest.next, .normal)
        XCTAssertEqual(VoicePlaybackRate.fast.label, "1.5x")
    }

    private func voiceDefaults() -> UserDefaults {
        let name = "voice-tests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testLiveModeIsOnOnlyWhenBothOldSettingsWereOn() {
        let cases: [(mode: String?, autoPlay: Bool?, live: Bool)] = [
            (nil, nil, false),
            ("holdToRecord", nil, false),
            ("holdToRecord", false, false),
            (nil, true, false),
            ("tapToggle", true, false),
            ("holdToRecord", true, true)
        ]
        for item in cases {
            let defaults = voiceDefaults()
            if let mode = item.mode { defaults.set(mode, forKey: "voice.recordingMode") }
            if let autoPlay = item.autoPlay { defaults.set(autoPlay, forKey: "voice.autoPlayInOpenChat") }
            XCTAssertEqual(LiveModeStorage(store: defaults).wrappedValue, item.live, "\(item)")
        }
    }

    func testLiveModeToggleSetsBothSettings() {
        let defaults = voiceDefaults()
        defaults.set("holdToRecord", forKey: "voice.recordingMode")
        let toggle = LiveModeStorage(store: defaults).projectedValue

        toggle.wrappedValue = true
        XCTAssertEqual(defaults.string(forKey: "voice.recordingMode"), "holdToRecord")
        XCTAssertTrue(defaults.bool(forKey: "voice.autoPlayInOpenChat"))
        XCTAssertTrue(LiveModeStorage(store: defaults).wrappedValue)

        toggle.wrappedValue = false
        XCTAssertEqual(defaults.string(forKey: "voice.recordingMode"), "tapToggle")
        XCTAssertFalse(defaults.bool(forKey: "voice.autoPlayInOpenChat"))
        XCTAssertFalse(LiveModeStorage(store: defaults).wrappedValue)
    }
}

final class PhotoSwipeDismissTests: XCTestCase {
    private func size(_ width: CGFloat, _ height: CGFloat) -> CGSize {
        CGSize(width: width, height: height)
    }

    func testOnlyDownwardDragOnUnzoomedPhotoBegins() {
        XCTAssertTrue(PhotoSwipeDismiss.shouldBegin(translation: size(4, 12), scale: 1))
        XCTAssertFalse(PhotoSwipeDismiss.shouldBegin(translation: size(4, 12), scale: 2.5))
        XCTAssertFalse(PhotoSwipeDismiss.shouldBegin(translation: size(4, -12), scale: 1))
        XCTAssertFalse(PhotoSwipeDismiss.shouldBegin(translation: size(-12, 4), scale: 1))
    }

    func testLongSwipeDismissesAndShortSwipeDoesNot() {
        XCTAssertTrue(PhotoSwipeDismiss.shouldDismiss(translation: size(0, 150), velocity: .zero))
        XCTAssertFalse(PhotoSwipeDismiss.shouldDismiss(translation: size(0, 60), velocity: .zero))
    }

    func testFastFlickDismissesEvenWhenShort() {
        XCTAssertTrue(PhotoSwipeDismiss.shouldDismiss(translation: size(0, 60), velocity: size(0, 1200)))
        XCTAssertFalse(PhotoSwipeDismiss.shouldDismiss(translation: size(0, 5), velocity: size(0, 1200)))
    }

    func testPushingBackUpCancels() {
        XCTAssertFalse(PhotoSwipeDismiss.shouldDismiss(translation: size(0, 200), velocity: size(0, -600)))
    }

    func testDragsOnVideoTimelineAreLeftToThePlayer() {
        XCTAssertTrue(PhotoSwipeDismiss.isOnTimeline(y: 780, playerHeight: 852, bottomInset: 34))
        XCTAssertFalse(PhotoSwipeDismiss.isOnTimeline(y: 700, playerHeight: 852, bottomInset: 34))
        // Landscape still leaves most of the screen for swiping.
        XCTAssertFalse(PhotoSwipeDismiss.isOnTimeline(y: 200, playerHeight: 393, bottomInset: 21))
    }

    func testBackgroundFadesWithDistance() {
        XCTAssertEqual(PhotoSwipeDismiss.backgroundOpacity(for: .zero), 1)
        XCTAssertEqual(PhotoSwipeDismiss.backgroundOpacity(for: size(0, 175)), 0.5, accuracy: 0.001)
        XCTAssertEqual(PhotoSwipeDismiss.backgroundOpacity(for: size(0, 900)), 0)
        XCTAssertEqual(PhotoSwipeDismiss.backgroundOpacity(for: size(0, -50)), 1)
    }
}
