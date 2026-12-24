import SwiftUI
import XCTest
@testable import Circumvent

@MainActor
final class LinkPreviewTests: XCTestCase {
    private var directory: URL!
    private let link = URL(string: "https://example.com/a")!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func picture(width: Int = 1200, height: Int = 630) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image {
            UIColor.orange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }.pngData()!
    }

    func testPicksTheFirstWebLink() {
        XCTAssertEqual(
            LinkPreviewRules.url(in: "me@example.com or 650-555-0103, see https://example.com/a and https://example.org")?
                .absoluteString,
            "https://example.com/a"
        )
        XCTAssertNil(LinkPreviewRules.url(in: "Call 650-555-0103"))
        XCTAssertNil(LinkPreviewRules.url(in: "No links here"))
    }

    func testNothingOnTheReadersOwnNetworkIsLoaded() {
        for address in [
            "http://192.168.1.1/reboot", "http://localhost:8080", "http://router/", "https://printer.local/",
            "http://[fe80::1]/", "https://name:pass@example.com/", "mailto:me@example.com", "https://localhost./"
        ] {
            XCTAssertFalse(LinkPreviewRules.canPreview(URL(string: address)!), address)
        }
        XCTAssertTrue(LinkPreviewRules.canPreview(
            URL(string: "https://www.facebook.com/share/v/1cMxBkW3dP/?mibextid=wwXIfr")!
        ))
    }

    func testPlainHTTPIsLoadedSecurely() {
        XCTAssertEqual(
            LinkPreviewRules.fetchURL(for: URL(string: "http://www.example.com/a?b=c")!).absoluteString,
            "https://www.example.com/a?b=c"
        )
        XCTAssertEqual(LinkPreviewRules.fetchURL(for: link), link)
    }

    func testNoCardWithoutATitleOrPicture() {
        XCTAssertNil(LinkPreview(.init(title: " \n", url: link)))
        XCTAssertNil(LinkPreview(.init(url: link, imageData: picture(), imageIsIcon: true)))
        XCTAssertNil(LinkPreview(.init(url: link, imageData: Data("not a picture".utf8))))
        XCTAssertNotNil(LinkPreview(.init(url: link, imageData: picture())))
        XCTAssertEqual(LinkPreview(.init(title: " A page ", url: link))?.content.title, "A page")
        XCTAssertEqual(LinkPreview(.init(title: "A", url: URL(string: "https://www.example.com/")!))?.siteName, "example.com")
    }

    func testVeryTallAndWidePicturesAreCropped() {
        XCTAssertEqual(LinkPreviewCard.pictureRatio(CGSize(width: 100, height: 400)), 1)
        XCTAssertEqual(LinkPreviewCard.pictureRatio(CGSize(width: 1000, height: 100)), 3)
        XCTAssertEqual(LinkPreviewCard.pictureRatio(CGSize(width: 300, height: 200)), 1.5)
    }

    func testLoadsOnceAndIsKeptOnDisk() async {
        var fetched: [URL] = []
        let url = link
        let store = LinkPreviewStore(directory: directory) {
            fetched.append($0)
            return .init(title: "A page", url: url)
        }
        let entry = store.entry(for: link)
        XCTAssertNil(entry.preview)
        let first = store.load(entry)
        let second = store.load(entry)
        await first?.value
        await second?.value
        XCTAssertEqual(entry.preview?.content.title, "A page")
        XCTAssertNil(store.load(entry))
        XCTAssertEqual(fetched, [link])

        let relaunched = LinkPreviewStore(directory: directory) { _ in nil }
        XCTAssertEqual(relaunched.entry(for: link).preview?.content.title, "A page")
        relaunched.removeAll()
        XCTAssertNil(relaunched.entry(for: link).preview)
    }

    func testAFailedLinkIsTriedAgainOnlyLater() async {
        var attempts = 0
        let store = LinkPreviewStore(directory: directory) { _ in
            attempts += 1
            return nil
        }
        let entry = store.entry(for: link)
        let start = Date()
        await store.load(entry, now: start)?.value
        XCTAssertNil(entry.preview)
        XCTAssertNil(store.load(entry, now: start.addingTimeInterval(60)))
        await store.load(entry, now: start.addingTimeInterval(LinkPreviewStore.retryDelay + 1))?.value
        XCTAssertEqual(attempts, 2)
    }

    func testAPreviewThatArrivesAfterSignOutIsNotKept() async {
        let url = link
        let store = LinkPreviewStore(directory: directory) { _ in .init(title: "A page", url: url) }
        let load = store.load(store.entry(for: link))
        store.removeAll()
        await load?.value
        XCTAssertNil(store.entry(for: link).preview)
    }

    func testPicturesAreScaledDown() throws {
        let data = try XCTUnwrap(LinkPreviewFetcher.scaled(picture(width: 2400, height: 1200)))
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(image.width, LinkPreviewFetcher.maxPixelSize)
        XCTAssertEqual(image.height, LinkPreviewFetcher.maxPixelSize / 2)
        XCTAssertNil(LinkPreviewFetcher.scaled(Data("not a picture".utf8)))
    }

    func testCardFitsItsSpace() throws {
        for data in [nil, picture()] {
            let preview = try XCTUnwrap(LinkPreview(.init(title: "A page about parks", url: link, imageData: data)))
            for width in [180.0, 400.0] {
                let host = UIHostingController(rootView: LinkPreviewCard(preview: preview, url: link))
                let size = host.sizeThatFits(in: CGSize(width: width, height: 2000))
                XCTAssertLessThanOrEqual(size.width, min(width, LinkPreviewCard.maxWidth) + 0.5)
                XCTAssertGreaterThan(size.height, 20)
                XCTAssertLessThan(size.height, 500)
            }
        }
    }
}
