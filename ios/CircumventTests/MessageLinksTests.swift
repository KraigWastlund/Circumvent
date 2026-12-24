import SwiftUI
import XCTest
@testable import Circumvent

final class MessageLinksTests: XCTestCase {
    private func found(_ text: String) -> [String] {
        MessageLinks.links(in: text).map {
            (text as NSString).substring(with: NSRange($0.range)) + " > " + $0.url.absoluteString
        }
    }

    func testFindsWebAddressesAndPhoneNumbers() {
        XCTAssertEqual(
            found("😂 Here: https://www.example.com/park\nand call me at 650-555-0103."),
            ["https://www.example.com/park > https://www.example.com/park", "650-555-0103 > tel:6505550103"]
        )
        XCTAssertEqual(found("see www.example.com."), ["www.example.com > http://www.example.com"])
        XCTAssertEqual(found("I can come by around 10. Sam can help too."), [])
        XCTAssertEqual(found(""), [])
    }

    func testOtherSchemesAreNotTappable() {
        XCTAssertEqual(found("facetime://6505550103 shortcuts://run-shortcut?name=x"), [])
    }

    func testPhoneURLs() {
        XCTAssertEqual(MessageLinks.phoneURL("+1 (650) 555-0103")?.absoluteString, "tel:+16505550103")
        XCTAssertEqual(MessageLinks.phoneURL("(650) 555-0103 ext. 12")?.absoluteString, "tel:6505550103,12")
        XCTAssertEqual(MessageLinks.phoneURL("1-800-FLOWERS")?.absoluteString, "tel:18003569377")
        XCTAssertNil(MessageLinks.phoneURL("-"))
    }

    func testLinksKeepFormattingAndAreCutToTheLine() throws {
        let text = "one\ngo to https://example.com now"
        var richText = RichText(text)
        let all = NSRange(location: 0, length: richText.length)
        // The style changes in the middle of the address.
        richText.updateStyle(in: NSRange(location: 18, length: all.length - 18)) { $0.bold = true }
        let line = richText.lineRanges[1]
        let shown = FormattedMessageText.attributed(
            richText, in: line, font: .body, background: (1, 1, 1), textColor: .black
        )
        XCTAssertEqual(String(shown.characters), "go to https://example.com now")
        let linked = shown.runs.filter { $0.link != nil }
        XCTAssertEqual(linked.map { String(shown[$0.range].characters) }.joined(), "https://example.com")
        XCTAssertEqual(linked.count, 2)
        for run in linked {
            XCTAssertEqual(run.link, URL(string: "https://example.com"))
            XCTAssertEqual(run.swiftUI.underlineStyle, .single)
            XCTAssertEqual(run.swiftUI.foregroundColor, .black)
        }
    }

    /// Links would otherwise be drawn in the app's tint, which vanishes on some bubbles.
    @MainActor
    func testLinksAreDrawnInTheTextColor() throws {
        var formatted = RichText("https://example.com")
        formatted.updateParagraphs(in: NSRange(location: 0, length: 1)) { $0.list = .bullet }
        var bold = RichText("https://example.com")
        bold.updateStyle(in: NSRange(location: 0, length: 5)) { $0.bold = true }
        for richText in [RichText("https://example.com"), bold, formatted] {
            for prefix in [nil, Text("Al ")] {
                let view = FormattedMessageText(
                    richText: richText, prefix: prefix, background: .black, textColor: .white
                )
                .foregroundStyle(.white)
                .padding(4)
                .background(.black)
                .tint(.red)
                let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
                let (width, height) = (image.width, image.height)
                var pixels = [UInt8](repeating: 0, count: width * height * 4)
                let context = try XCTUnwrap(CGContext(
                    data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                var brightest = 0
                for i in stride(from: 0, to: pixels.count, by: 4) {
                    let (r, g) = (Int(pixels[i]), Int(pixels[i + 1]))
                    XCTAssertLessThan(abs(r - g), 40)
                    if abs(r - g) >= 40 { return }
                    brightest = max(brightest, g)
                }
                XCTAssertGreaterThan(brightest, 200)
            }
        }
    }

    /// A long press on a message with a link must give way to scrolling the thread (#170).
    @MainActor
    func testLongPressOnLinksGivesWayToScrolling() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Uses SwiftUI's own gesture before iOS 18") }
        let coordinator = ScrollFriendlyLongPress.Coordinator()
        let longPress = UILongPressGestureRecognizer()
        XCTAssertFalse(coordinator.gestureRecognizer(
            longPress, shouldRecognizeSimultaneouslyWith: UIScrollView().panGestureRecognizer
        ))
        XCTAssertTrue(coordinator.gestureRecognizer(
            longPress, shouldRecognizeSimultaneouslyWith: UITapGestureRecognizer()
        ))
    }
}
