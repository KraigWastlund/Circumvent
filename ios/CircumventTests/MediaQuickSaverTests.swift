import SwiftUI
import XCTest
@testable import Circumvent

@MainActor
final class MediaQuickSaverTests: XCTestCase {
    private struct Failure: Error {}

    private let photo = MediaViewerTarget.image(path: "chats/c/media/u/m.jpg", previewPath: nil)
    private let video = MediaViewerTarget.video(path: "chats/c/media/u/m.mp4")
    private var saved: [URL] = []

    private func makeSaver(
        allowed: Bool = true,
        savedDuration: Duration = .zero,
        download: @escaping (MediaViewerTarget) async throws -> Void = { _ in },
        saveFails: Bool = false
    ) -> MediaQuickSaver {
        MediaQuickSaver(savedDuration: savedDuration) {
            MediaExporter(
                requestAccess: { allowed },
                download: { target, file in
                    try await download(target)
                    try Data("media".utf8).write(to: file)
                },
                addToLibrary: { file, _ in
                    if saveFails { throw Failure() }
                    self.saved.append(file)
                }
            )
        }
    }

    private func wait(for phase: MediaQuickSaver.Phase?, of target: MediaViewerTarget, in saver: MediaQuickSaver) async {
        for _ in 0..<500 where saver.phases[target.id] != phase {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(saver.phases[target.id], phase)
    }

    func testShowsSavingThenACheckmarkThenTheButtonAgain() async throws {
        let saver = makeSaver(savedDuration: .milliseconds(300))
        let save = saver.save(photo)
        XCTAssertEqual(saver.phases, [photo.id: .saving])
        await wait(for: .saved, of: photo, in: saver)
        await save?.value
        XCTAssertTrue(saver.phases.isEmpty)
        XCTAssertNil(saver.problem)
        XCTAssertEqual(saved.count, 1)
        // The downloaded copy doesn't stay behind.
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(saved.first).path))
    }

    func testTappingAgainDoesNotSaveTwice() async {
        let saver = makeSaver()
        let save = saver.save(photo)
        XCTAssertNil(saver.save(photo))
        await save?.value
        XCTAssertEqual(saved.count, 1)
        await saver.save(photo)?.value
        XCTAssertEqual(saved.count, 2)
    }

    func testMessagesAreSavedIndependently() async {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let video = video
        let saver = makeSaver(download: { target in
            if target == video { for await _ in gate {} }
        })
        let slow = saver.save(video)
        await saver.save(photo)?.value
        XCTAssertEqual(saver.phases, [video.id: .saving])
        open.finish()
        await slow?.value
        XCTAssertTrue(saver.phases.isEmpty)
        XCTAssertEqual(saved.count, 2)
    }

    func testFailuresSaySoAndBringTheButtonBack() async {
        let cases: [(MediaQuickSaver, MediaExporter.Problem)] = [
            (makeSaver(allowed: false), .savingNotAllowed),
            (makeSaver(download: { _ in throw Failure() }), .downloadFailed(.video)),
            (makeSaver(saveFails: true), .saveFailed(.video)),
        ]
        for (saver, problem) in cases {
            await saver.save(video)?.value
            XCTAssertEqual(saver.problem, problem)
            XCTAssertTrue(saver.phases.isEmpty)
        }
        XCTAssertTrue(saved.isEmpty)
    }

    // MARK: Layout

    private static let photoWidth: CGFloat = 240

    private func width(of type: MessageType, _ placement: SaveButtonPlacement, in available: CGFloat) -> CGFloat {
        let message = Message(
            id: "m", chatId: "c", senderId: "u", type: type, mediaPath: "chats/c/media/u/m.jpg", createdAt: Date()
        )
        let content = Color.gray
            .frame(width: Self.photoWidth, height: 100)
            .saveButton(for: message, placement)
        return UIHostingController(rootView: content)
            .sizeThatFits(in: CGSize(width: available, height: 1000)).width
    }

    func testButtonIsBesidePhotosAndVideosOnly() {
        for placement in [SaveButtonPlacement.before, .after] {
            XCTAssertEqual(width(of: .image, placement, in: 340), Self.photoWidth + 40)
            XCTAssertEqual(width(of: .video, placement, in: 340), Self.photoWidth + 40)
            XCTAssertEqual(width(of: .text, placement, in: 340), Self.photoWidth)
            XCTAssertEqual(width(of: .audio, placement, in: 340), Self.photoWidth)
        }
    }

    func testButtonMovesOntoThePictureWithoutRoom() {
        XCTAssertEqual(width(of: .image, .after, in: 260), Self.photoWidth)
        XCTAssertEqual(width(of: .image, .onTop, in: 340), Self.photoWidth)
    }
}
