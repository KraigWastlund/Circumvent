import AVKit
import XCTest
@testable import Circumvent

final class MediaViewerPagesTests: XCTestCase {
    private func message(
        _ id: String, _ type: MessageType = .image, at seconds: TimeInterval, deleted: Bool = false
    ) -> Message {
        Message(
            id: id, chatId: "c1", senderId: "alice", type: type,
            mediaPath: type == .text ? nil : "chats/c1/media/alice/\(id)", thumbnailPath: "thumb-\(id)",
            createdAt: Date(timeIntervalSince1970: seconds), isDeleted: deleted
        )
    }

    func testPhotosAndVideosAreOldestFirst() {
        let items = MediaViewerPages.items(thread: [
            message("a", at: 1), message("text", .text, at: 2), message("b", .video, at: 3),
            message("deleted", at: 4, deleted: true), message("voice", .audio, at: 5), message("c", at: 6)
        ])
        XCTAssertEqual(items.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(items[1].target, .video(path: "chats/c1/media/alice/b", previewPath: "thumb-b"))
        XCTAssertEqual(MediaViewerPages.positionLabel(index: 1, count: items.count), "2 of 3")
    }

    func testAlbumAddsPhotosNotLoadedInTheChat() {
        let items = MediaViewerPages.items(
            thread: [message("c", at: 3), message("d", at: 4, deleted: true), message("e", at: 5)],
            album: [message("d", at: 4), message("a", at: 1), message("c", at: 3), message("b", .video, at: 2)]
        )
        // d was deleted, which the album doesn't know yet.
        XCTAssertEqual(items.map(\.id), ["a", "b", "c", "e"])
    }
}

@MainActor
final class MediaPagerTests: XCTestCase {
    private func item(_ id: String) -> MediaViewerItem {
        MediaViewerItem(id: id, target: .image(path: "test/\(id).jpg", previewPath: nil))
    }

    override func setUp() async throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).jpegData(withCompressionQuality: 1) {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        for id in ["a", "b", "c", "d", "e"] { MediaImageCache.shared.insert(picture, for: "test/\(id).jpg") }
    }

    func testPagesBesideTheCurrentOneLoadAhead() {
        let pager = MediaPagerController(items: ["a", "b", "c", "d", "e"].map(item), startId: "c")
        pager.loadViewIfNeeded()
        XCTAssertEqual(Set(pager.pages.keys), ["b", "c", "d"])
        XCTAssertTrue(pager.pages.values.allSatisfy(\.isViewLoaded))
        let current = pager.pages["c"]!
        XCTAssertEqual((pager.pageViewController(pager, viewControllerBefore: current) as? MediaPageController)?.id, "b")
        XCTAssertEqual((pager.pageViewController(pager, viewControllerAfter: current) as? MediaPageController)?.id, "d")
    }

    func testOlderPhotosAddedWhileOpenKeepThePage() {
        let pager = MediaPagerController(items: [item("c"), item("d")], startId: "c")
        pager.loadViewIfNeeded()
        let current = pager.pages["c"]!
        XCTAssertNil(pager.pageViewController(pager, viewControllerBefore: current))
        pager.show(["a", "b", "c", "d"].map(item))
        XCTAssertTrue(pager.viewControllers?.first === current)
        XCTAssertEqual((pager.pageViewController(pager, viewControllerBefore: current) as? MediaPageController)?.id, "b")
        pager.show([item("a"), item("c")])
        XCTAssertEqual((pager.pageViewController(pager, viewControllerBefore: current) as? MediaPageController)?.id, "a")
        XCTAssertNil(pager.pageViewController(pager, viewControllerAfter: current))
    }

    func testPhotoIsFittedInTheMiddleAndKeepsItsZoomForTheFullPhoto() {
        let photo = { (size: CGSize) in UIGraphicsImageRenderer(size: size).image { _ in } }
        let view = PhotoZoomView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.image = photo(CGSize(width: 40, height: 30))
        view.layoutIfNeeded()
        XCTAssertEqual(view.subviews.first?.frame, CGRect(x: 0, y: 250, width: 400, height: 300))
        view.zoomScale = 2
        view.image = photo(CGSize(width: 401, height: 300))
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, 2)
        XCTAssertEqual(view.contentSize.width, 800, accuracy: 1)
        view.frame.size = CGSize(width: 800, height: 400)
        view.layoutIfNeeded()
        XCTAssertEqual(view.zoomScale, 1)
        XCTAssertEqual(view.subviews.first?.frame.height ?? 0, 400, accuracy: 1)
    }

    func testVideoPausesWhenItLeavesTheScreenAndGoesOnWhenItIsBack() throws {
        var left: VideoPlayback?
        let page = VideoPageController(
            id: "v", path: "test/v.mp4", previewPath: nil, playback: VideoPlayback()
        ) { left = $0 }
        page.loadViewIfNeeded()
        page.start(URL(fileURLWithPath: "/missing.mp4"))
        let player = try XCTUnwrap(page.children.compactMap { ($0 as? AVPlayerViewController)?.player }.first)
        page.setCurrent(true)
        XCTAssertEqual(player.rate, 0, "One reached by swiping waits for Play")
        XCTAssertFalse(page.playButton.isHidden)
        page.playTapped()
        XCTAssertEqual(player.rate, 1)
        XCTAssertTrue(page.playButton.isHidden)
        page.setCurrent(false)
        XCTAssertEqual(player.rate, 0)
        XCTAssertEqual(left?.isPlaying, true)
        page.setCurrent(true)
        XCTAssertEqual(player.rate, 1)
        page.setCurrent(false)
    }
}
