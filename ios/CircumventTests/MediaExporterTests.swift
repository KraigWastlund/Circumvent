import XCTest
@testable import Circumvent

@MainActor
final class MediaExporterTests: XCTestCase {
    private struct Failure: Error {}

    private let photo = MediaViewerTarget.image(path: "chats/c/media/u/m.jpg", previewPath: nil)
    private let video = MediaViewerTarget.video(path: "chats/c/media/u/m.mp4")

    private var downloads = 0
    private var saved: [(url: URL, kind: MediaKind)] = []

    private func makeExporter(
        allowed: Bool = true,
        downloadFails: Bool = false,
        saveFails: Bool = false,
        beforeSave: @escaping () -> Void = {}
    ) -> MediaExporter {
        MediaExporter(
            requestAccess: { allowed },
            download: { _, file in
                self.downloads += 1
                if downloadFails { throw Failure() }
                try Data("media".utf8).write(to: file)
            },
            addToLibrary: { url, kind in
                beforeSave()
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
                if saveFails { throw Failure() }
                self.saved.append((url, kind))
            }
        )
    }

    func testSavesPhotoAndVideo() async {
        for (target, name) in [(photo, "Yak Yak Photo.jpg"), (video, "Yak Yak Video.mp4")] {
            let exporter = makeExporter()
            await exporter.save(target)
            XCTAssertTrue(exporter.didSave)
            XCTAssertNil(exporter.problem)
            XCTAssertNil(exporter.activity)
            XCTAssertEqual(saved.last?.url.lastPathComponent, name)
            XCTAssertEqual(saved.last?.kind, target.kind)
            exporter.close()
        }
    }

    func testSavingNotAllowedSaysSoWithoutDownloading() async {
        let exporter = makeExporter(allowed: false)
        await exporter.save(photo)
        XCTAssertEqual(exporter.problem, .savingNotAllowed)
        XCTAssertFalse(exporter.didSave)
        XCTAssertNil(exporter.activity)
        XCTAssertEqual(downloads, 0)
    }

    func testFailuresAreReported() async {
        let offline = makeExporter(downloadFails: true)
        await offline.save(photo)
        XCTAssertEqual(offline.problem, .downloadFailed(.image))
        XCTAssertFalse(offline.didSave)
        offline.problem = nil
        await offline.share(video)
        XCTAssertEqual(offline.problem, .downloadFailed(.video))
        XCTAssertNil(offline.sharedFile)

        let full = makeExporter(saveFails: true)
        await full.save(video)
        XCTAssertEqual(full.problem, .saveFailed(.video))
        XCTAssertFalse(full.didSave)
        full.close()
    }

    func testShareNeedsNoPhotosAccessAndReusesTheDownload() async throws {
        let exporter = makeExporter(allowed: false)
        await exporter.share(photo)
        let file = try XCTUnwrap(exporter.sharedFile?.url)
        XCTAssertNil(exporter.problem)
        await exporter.share(photo)
        XCTAssertEqual(downloads, 1)
        exporter.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testEachPhotoHasItsOwnFile() async throws {
        let exporter = makeExporter()
        await exporter.save(photo)
        XCTAssertEqual(exporter.target, photo)
        let other = MediaViewerTarget.image(path: "chats/c/media/u/other.jpg", previewPath: nil)
        await exporter.save(other)
        XCTAssertEqual(exporter.target, other)
        XCTAssertEqual(downloads, 2)
        XCTAssertNotEqual(saved[0].url, saved[1].url)
        exporter.close()
    }

    func testSwipingAwayCancelsTheShareSheet() async {
        var exporter: MediaExporter!
        exporter = MediaExporter(download: { _, file in
            try Data("media".utf8).write(to: file)
            await exporter.cancelShare()
        })
        await exporter.share(photo)
        XCTAssertNil(exporter.sharedFile)
        XCTAssertNil(exporter.activity)
        exporter.close()
    }

    func testClosingDuringSaveStillSavesThenCleansUp() async throws {
        var exporter: MediaExporter!
        exporter = makeExporter(beforeSave: { exporter.close() })
        await exporter.save(photo)
        let file = try XCTUnwrap(saved.first?.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAppExplainsWhyItAddsToPhotos() {
        let text = Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") as? String
        XCTAssertTrue(text?.contains("Yak Yak") == true)
    }
}
