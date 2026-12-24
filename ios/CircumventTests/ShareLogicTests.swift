import XCTest
@testable import Circumvent

final class ShareLogicTests: XCTestCase {
    private func kind(_ types: String...) -> ShareLogic.Kind? { ShareLogic.kind(ofTypes: types)?.kind }

    func testPhotosAndVideos() {
        XCTAssertEqual(kind("public.heic", "public.jpeg"), .media(.image))
        XCTAssertEqual(kind("com.apple.quicktime-movie"), .media(.video))
        XCTAssertEqual(kind("public.png", "public.file-url"), .media(.image))
        XCTAssertEqual(kind("public.url", "public.jpeg"), .media(.image))
        XCTAssertEqual(ShareLogic.kind(ofTypes: ["public.url", "public.jpeg"])?.type, "public.jpeg")
    }

    func testLinksAndText() {
        XCTAssertEqual(kind("public.url"), .link)
        XCTAssertEqual(kind("public.plain-text"), .text)
        XCTAssertEqual(kind("public.utf8-plain-text"), .text)
        XCTAssertEqual(kind("public.url", "public.plain-text"), .link)
    }

    func testOtherThingsCantBeSent() {
        XCTAssertNil(kind("com.adobe.pdf", "public.file-url"))
        XCTAssertNil(kind("public.plain-text", "public.file-url"))
        XCTAssertNil(kind("public.vcard"))
        XCTAssertNil(kind())
    }

    func testMessageJoinsTextAndLinks() {
        XCTAssertEqual(ShareLogic.message(texts: ["Look"], links: ["https://a.com"]), "Look\nhttps://a.com")
        XCTAssertEqual(
            ShareLogic.message(texts: ["Look https://a.com"], links: ["https://a.com"]), "Look https://a.com"
        )
        XCTAssertEqual(ShareLogic.message(texts: [" \n"], links: [" https://a.com "]), "https://a.com")
        XCTAssertEqual(ShareLogic.message(texts: [], links: []), "")
    }

    func testLimitMatchesTheApp() {
        XCTAssertEqual(ShareLogic.maxTextLength, MessageEditing.maxLength)
        XCTAssertNil(ShareLogic.limitText(for: String(repeating: "a", count: 4000) + "\n"))
        XCTAssertEqual(
            ShareLogic.limitText(for: String(repeating: "a", count: 4001)),
            MessageEditing.limitText(for: RichText(String(repeating: "a", count: 4001)))
        )
    }

    func testProgressLabel() {
        XCTAssertEqual(ShareLogic.progressLabel(kinds: [.video], index: 0), "Sending video…")
        XCTAssertEqual(ShareLogic.progressLabel(kinds: [.image, .image], index: 1), "Sending photo 2 of 2…")
        XCTAssertEqual(ShareLogic.progressLabel(kinds: [.image, .video], index: 0), "Sending item 1 of 2…")
    }

    func testSkippedText() {
        XCTAssertEqual(ShareLogic.skippedText(reasons: ["Too big."], total: 1), "Too big.")
        XCTAssertEqual(
            ShareLogic.skippedText(reasons: ["Too big.", "Too big."], total: 3), "2 of 3 couldn't be sent. Too big."
        )
    }

    func testChatSearch() {
        XCTAssertTrue(ShareLogic.matches(title: "Brenda", search: ""))
        XCTAssertTrue(ShareLogic.matches(title: "José & Brenda", search: " jose "))
        XCTAssertFalse(ShareLogic.matches(title: "Brenda", search: "Logan"))
    }

    /// The extension has to be inside the app, with the app's version, or the App Store rejects it.
    func testExtensionIsEmbeddedWithTheAppsVersion() throws {
        let url = try XCTUnwrap(Bundle.main.builtInPlugInsURL).appendingPathComponent("ShareExtension.appex")
        let share = try XCTUnwrap(Bundle(url: url)?.infoDictionary)
        let app = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(share["CFBundleVersion"] as? String, app["CFBundleVersion"] as? String)
        XCTAssertEqual(
            share["CFBundleShortVersionString"] as? String, app["CFBundleShortVersionString"] as? String
        )
        XCTAssertEqual(share["KeychainAccessGroup"] as? String, app["KeychainAccessGroup"] as? String)
    }
}
