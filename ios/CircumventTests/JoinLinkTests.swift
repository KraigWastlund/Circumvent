import CoreImage
import XCTest
@testable import Circumvent

final class JoinLinkTests: XCTestCase {
    private let code = "AbC_123-xyzAbC_123-xyz"

    func testReadsTheCodeFromBothKindsOfLink() throws {
        let web = try XCTUnwrap(JoinLink.url(code: code))
        XCTAssertEqual(web.absoluteString, "https://circumvent-ktw.web.app/join#\(code)")
        XCTAssertEqual(JoinLink.code(from: web), code)
        XCTAssertEqual(JoinLink.code(from: URL(string: "yakyak://join/\(code)")!), code)
    }

    func testIgnoresOtherLinks() {
        for link in [
            "yakyak://join", "yakyak://join/short", "yakyak://join/\(code)/x", "yakyak://chat/\(code)",
            "https://circumvent-ktw.web.app/join", "https://circumvent-ktw.web.app/other#\(code)",
            "https://example.com/join#\(code)", "app-1-380693005110-ios-366734c1038eb84bd0a997://join/\(code)",
        ] {
            XCTAssertNil(JoinLink.code(from: URL(string: link)!), link)
        }
        XCTAssertNil(JoinLink.url(code: "a b"))
    }

    func testAppOpensItsOwnScheme() throws {
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        XCTAssertTrue(types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains(JoinLink.scheme) == true })
    }

    func testQRCodeHoldsTheLink() throws {
        let url = try XCTUnwrap(JoinLink.url(code: code))
        let image = try XCTUnwrap(JoinLink.qrCode(for: url)?.cgImage)
        // The light border the screen adds, which readers need.
        let framed = CIImage(cgImage: image).composited(
            over: CIImage(color: .white).cropped(to: CGRect(x: -60, y: -60, width: image.width + 120, height: image.height + 120))
        )
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
        let found = detector?.features(in: framed).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(found, [url.absoluteString])
    }

    func testDecodesTheServersAnswer() throws {
        let decode = { (json: String) in try JSONDecoder().decode(JoinLinkInfo.self, from: Data(json.utf8)) }
        XCTAssertEqual(
            try decode(#"{"status":"member","chatId":"c","title":"Fam"}"#),
            JoinLinkInfo(status: .member, title: "Fam", chatId: "c")
        )
        XCTAssertEqual(try decode(#"{"status":"open"}"#).groupName, "this group")
    }

    func testWording() {
        XCTAssertEqual(JoinRequests.summary(names: ["Pat"]), "Pat asked to join")
        XCTAssertEqual(JoinRequests.summary(names: ["Pat", "Sam"]), "2 people asked to join")
        XCTAssertEqual(JoinLink.shareText(groupTitle: "Fam"), "Join “Fam” on Yak Yak")
        XCTAssertEqual(JoinLink.shareText(groupTitle: nil), "Join our group on Yak Yak")
    }
}
