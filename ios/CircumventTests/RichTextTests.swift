import SwiftUI
import UIKit
import XCTest
@testable import Circumvent

final class RichTextTests: XCTestCase {
    private func range(_ location: Int, _ length: Int) -> NSRange { NSRange(location: location, length: length) }

    private func roundTrip(_ richText: RichText) throws -> RichText {
        let wire = try XCTUnwrap(MessageFormatting(richText)?.wireString)
        return RichText(text: richText.text, formatting: MessageFormatting(wire: wire))
    }

    // MARK: Text changes

    func testTypingUsesTheGivenStyleAndKeepsTheRest() {
        var text = RichText("Hello")
        text.updateStyle(in: range(0, 2)) { $0.bold = true }
        var italic = RichTextStyle()
        italic.italic = true
        text.replace(range(5, 0), with: "!", style: italic)
        XCTAssertEqual(text.text, "Hello!")
        XCTAssertEqual(text.styles.map(\.bold), [true, true, false, false, false, false])
        XCTAssertEqual(text.styles.map(\.italic), [false, false, false, false, false, true])
    }

    func testReplacedTextKeepsItsStyleEvenWhenAWiderRangeIsReported() {
        var text = RichText("see teh cat")
        text.updateStyle(in: range(4, 3)) { $0.bold = true }
        text.replace(range(0, 11), with: "see the cat", style: .plain)
        XCTAssertEqual(text.styles.enumerated().filter { $0.element.bold }.map(\.offset), [4, 5, 6])
    }

    func testLineBreaksSplitAndMergeLines() {
        var text = RichText("one\ntwo")
        text.updateParagraphs(in: range(4, 0)) { $0.list = .number }
        XCTAssertEqual(text.listNumbers, [nil, 1])
        text.replace(range(7, 0), with: "\nthree\n", style: .plain)
        XCTAssertEqual(text.listNumbers, [nil, 1, 2, 3])
        XCTAssertEqual(text.lineRanges, [0..<3, 4..<7, 8..<13, 14..<14])
        text.replace(range(3, 1), with: "", style: .plain)
        XCTAssertEqual(text.text, "onetwo\nthree\n")
        XCTAssertEqual(text.paragraphs.map(\.list), [.none, .number, .number])
        text.replace(range(0, text.length), with: "", style: .plain)
        XCTAssertEqual(text.paragraphs.count, 1)
    }

    func testSelectionEndingAfterALineBreakSkipsTheNextLine() {
        var text = RichText("a\nb\nc")
        text.updateParagraphs(in: range(0, 4)) { $0.alignment = .center }
        XCTAssertEqual(text.paragraphs.map(\.alignment), [.center, .center, .left])
    }

    func testNumbersRestartAfterAnotherKindOfLine() {
        var text = RichText("a\nb\nc\nd")
        text.updateParagraphs(in: range(0, 7)) { $0.list = .number }
        text.updateParagraphs(in: range(4, 0)) { $0.list = .bullet }
        XCTAssertEqual(text.listNumbers, [1, 2, nil, 1])
    }

    func testSyncKeepsFormattingAroundAChange() {
        var text = RichText("big day")
        text.updateStyle(in: range(0, 3)) { $0.size = .large }
        text.sync(to: "big happy day 🎉")
        XCTAssertEqual(text.text, "big happy day 🎉")
        XCTAssertEqual(text.runs(in: 0..<text.length).first?.range, 0..<3)
        text.sync(to: "")
        XCTAssertTrue(text.isPlain)
    }

    func testCommonStyle() {
        var text = RichText("abcd")
        text.updateStyle(in: range(0, 4)) { $0.bold = true }
        text.updateStyle(in: range(0, 2)) { $0.italic = true; $0.highlight = .pink }
        XCTAssertTrue(text.commonStyle(in: range(0, 4)).bold)
        XCTAssertFalse(text.commonStyle(in: range(0, 4)).italic)
        XCTAssertNil(text.commonStyle(in: range(1, 2)).highlight)
        XCTAssertEqual(text.commonStyle(in: range(0, 2)).highlight, .pink)
    }

    func testTrimmingMovesFormattingAlong() {
        var text = RichText("\n  Hi\nyou \n\n")
        text.updateStyle(in: range(3, 2)) { $0.bold = true }
        text.updateParagraphs(in: range(6, 0)) { $0.list = .bullet }
        let trimmed = text.trimmed()
        XCTAssertEqual(trimmed.text, "Hi\nyou")
        XCTAssertEqual(trimmed.styles.map(\.bold), [true, true, false, false, false, false])
        XCTAssertEqual(trimmed.paragraphs.map(\.list), [.none, .bullet])
        XCTAssertEqual(RichText(" \n ").trimmed(), RichText())
    }

    // MARK: Storage

    func testEverythingSurvivesSaving() throws {
        var text = RichText("Hé 🎉 list\none\ntwo\nend")
        text.updateStyle(in: range(0, 5)) {
            $0.bold = true
            $0.italic = true
            $0.underline = true
            $0.strikethrough = true
            $0.highlight = .green
            $0.colorHex = "#12AB34"
            $0.size = .large
        }
        text.updateStyle(in: range(6, 4)) { $0.size = .small }
        text.updateParagraphs(in: range(11, 6)) { $0.list = .number }
        text.updateParagraphs(in: range(19, 0)) { $0.alignment = .right }
        XCTAssertEqual(try roundTrip(text), text)
    }

    func testPlainTextSavesNoFormatting() {
        XCTAssertNil(MessageFormatting(RichText("Hello\nthere")))
    }

    func testFormattingOfOtherWordsIsIgnored() throws {
        var text = RichText("Hello")
        text.updateStyle(in: range(0, 5)) { $0.bold = true }
        let formatting = MessageFormatting(text)
        // An older app changed only the text.
        XCTAssertTrue(RichText(text: "Howdy", formatting: formatting).isPlain)
        XCTAssertFalse(RichText(text: "Hello", formatting: formatting).isPlain)
    }

    func testBadFormattingIsSkipped() {
        let hash = MessageFormatting.fingerprint("Hi")
        let bad = """
        {"v":1,"h":"\(hash)","r":[{"s":-1,"n":2,"b":true},{"s":1,"n":\(Int.max),"b":true},{"s":0,"n":1,"c":"red","h":"plaid","z":"huge"}],\
        "p":[{"s":0,"n":2,"l":"bullet"},{"s":0,"n":1,"l":"stars","a":"up"}]}
        """
        let formatting = MessageFormatting(wire: bad)
        XCTAssertNotNil(formatting)
        XCTAssertTrue(RichText(text: "Hi", formatting: formatting).isPlain)
        XCTAssertNil(MessageFormatting(wire: "not json"))
        XCTAssertNil(MessageFormatting(wire: 5))
        XCTAssertNil(MessageFormatting(wire: bad.replacingOccurrences(of: "\"v\":1", with: "\"v\":2")))
        XCTAssertNil(MessageFormatting(wire: String(repeating: "a", count: MessageFormatting.maxWireLength + 1)))
    }

    func testTooMuchFormattingCantBeSent() {
        var text = RichText(String(repeating: "ab", count: 1000))
        XCTAssertNil(MessageEditing.limitText(for: text))
        for index in stride(from: 0, to: 2000, by: 2) {
            text.updateStyle(in: range(index, 1)) { $0.colorHex = "#FF0000" }
        }
        XCTAssertNotNil(MessageEditing.limitText(for: text))
    }

    func testMapperReadsFormattingOfTextMessagesOnly() throws {
        var text = RichText("Hello")
        text.updateStyle(in: range(0, 5)) { $0.bold = true }
        var data: [String: Any] = [
            "senderId": "alice", "type": "text", "text": "Hello", "createdAt": Date(),
            "formatting": try XCTUnwrap(MessageFormatting(text)?.wireString)
        ]
        let message = try XCTUnwrap(FirestoreMapper.message(id: "m1", chatId: "c1", data: data))
        XCTAssertEqual(MessageHelpers.richText(for: message), text)
        XCTAssertEqual(MessageHelpers.previewText(for: message), "Hello")

        data["deleted"] = true
        XCTAssertNil(FirestoreMapper.message(id: "m1", chatId: "c1", data: data)?.formatting)
        data["deleted"] = nil
        data["type"] = "image"
        XCTAssertNil(FirestoreMapper.message(id: "m1", chatId: "c1", data: data)?.formatting)
    }

    func testChangingOnlyTheFormattingCanBeSaved() {
        let message = Message(id: "m1", chatId: "c1", senderId: "alice", type: .text, text: "Hello", createdAt: Date())
        var text = RichText("Hello")
        XCTAssertNil(MessageEditing.textToSave(text, effect: nil, for: message))
        text.updateStyle(in: range(0, 1)) { $0.bold = true }
        XCTAssertEqual(MessageEditing.textToSave(text, effect: nil, for: message), text)

        var formatted = message
        formatted.formatting = MessageFormatting(text)
        XCTAssertNil(MessageEditing.textToSave(text, effect: nil, for: formatted))
        XCTAssertEqual(MessageEditing.textToSave(RichText("Hello"), effect: nil, for: formatted)?.isPlain, true)
    }

    // MARK: Colors and layout

    func testPickedColorsStayUnlessTheyWouldVanish() throws {
        let red = try XCTUnwrap(ProfileBubbleColors.rgb("#D02020"))
        let shown = try XCTUnwrap(RichTextColors.text("#D02020", on: (1, 1, 1)))
        XCTAssertTrue(red == shown)
        let black = try XCTUnwrap(RichTextColors.text("#000000", on: (0, 0, 0)))
        XCTAssertGreaterThanOrEqual(ProfileAccent.contrast(black, (0, 0, 0)), RichTextColors.minContrast)
        var highlighted = RichTextStyle()
        highlighted.highlight = .yellow
        let onYellow = try XCTUnwrap(RichTextColors.text(for: highlighted, on: (0, 0, 0)))
        XCTAssertTrue(onYellow == (0, 0, 0))
        XCTAssertNil(RichTextColors.text(for: .plain, on: (0, 0, 0)))
    }

    @MainActor
    private func size(_ view: some View, width: CGFloat = 300) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 10_000))
    }

    @MainActor
    func testFormattedTextLayout() {
        let plain = RichText("Hi")
        var large = plain
        large.updateStyle(in: range(0, 2)) { $0.size = .large }
        var bullet = plain
        bullet.updateParagraphs(in: range(0, 0)) { $0.list = .bullet }
        var centered = plain
        centered.updateParagraphs(in: range(0, 0)) { $0.alignment = .center }

        for font in [MessageTextFont.body, .footnote, .handwriting] {
            func measured(_ text: RichText) -> CGSize {
                size(FormattedMessageText(richText: text, font: font, background: .white))
            }
            XCTAssertGreaterThan(measured(large).height, measured(plain).height)
            XCTAssertGreaterThan(measured(bullet).width, measured(plain).width)
            XCTAssertLessThan(measured(bullet).width, 100)
            XCTAssertEqual(measured(centered).width, 300, accuracy: 1)
        }
        // Compact's name in front keeps the formatting of the message.
        func compact(_ text: RichText) -> CGSize {
            size(FormattedMessageText(richText: text, font: .footnote, prefix: Text("Al "), background: .white))
        }
        var italic = plain
        italic.updateStyle(in: range(0, 1)) { $0.italic = true }
        XCTAssertGreaterThan(compact(large).height, compact(italic).height)
    }

    func testBigEmojiCount() {
        for (text, count) in [
            ("😀", 1), ("😀😂", 2), ("🎉 🎂 🎁", 3), ("❤️", 1), ("👍🏽", 1), ("☝🏽", 1), ("👨‍👩‍👧‍👦🏳️‍🌈🇺🇸", 3), ("1️⃣", 1),
        ] {
            XCTAssertEqual(BigEmoji.count(in: RichText(text)), count, text)
        }
        for text in ["", " ", "😀😀😀😀", "Hi 😀", "😀!", "123", "1", "#", "©", "™", "\u{2764}\u{FE0E}", "😀\n😀"] {
            XCTAssertNil(BigEmoji.count(in: RichText(text)), text)
        }
        var styled = RichText("😀")
        let all = range(0, styled.length)
        styled.updateStyle(in: all) { $0.bold = true; $0.size = .large }
        XCTAssertEqual(BigEmoji.count(in: styled), 1)
        styled.updateStyle(in: all) { $0.size = .small }
        XCTAssertNil(BigEmoji.count(in: styled))
        var listed = RichText("😀")
        listed.updateParagraphs(in: range(0, 0)) { $0.list = .bullet }
        XCTAssertNil(BigEmoji.count(in: listed))
    }

    @MainActor
    func testBigEmojiLayout() {
        for font in [MessageTextFont.body, .footnote, .handwriting] {
            func measured(_ text: String) -> CGSize {
                size(FormattedMessageText(richText: RichText(text), font: font, background: .white))
            }
            XCTAssertGreaterThan(measured("😀").height, measured("😀😀😀").height)
            XCTAssertGreaterThan(measured("😀😀😀").height, measured("😀😀😀😀").height * 1.5)
            // On one line inside a Sticky Note.
            XCTAssertLessThanOrEqual(measured("😀 😀 😀").width, 230 - 24)
            XCTAssertEqual(measured("😀 😀 😀").height, measured("😀😀😀").height, accuracy: 1)
        }
    }

    /// A centered message in a bubble uses the row's width, leaving room on the other side.
    @MainActor
    func testCenteredBubbleIsWide() {
        var text = RichText("Hi")
        text.updateParagraphs(in: range(0, 0)) { $0.alignment = .center }
        var width: CGFloat = 0
        let layout = HStack(spacing: 6) {
            Spacer(minLength: 48)
            FormattedMessageText(richText: text, background: .white)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .layoutPriority(1)
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        window.rootViewController = UIHostingController(rootView: layout)
        window.isHidden = false
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(width, 246, accuracy: 1)
    }
}

@MainActor
final class RichTextEditorTests: XCTestCase {
    private var window: UIWindow?

    private func makeController(_ text: RichText) -> RichTextEditorController {
        let controller = RichTextEditorController(text)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        window.rootViewController = UIViewController()
        controller.textView.frame = window.bounds
        window.rootViewController?.view.addSubview(controller.textView)
        window.isHidden = false
        self.window = window
        settle()
        return controller
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    override func tearDown() async throws { window = nil }

    func testFormattingTheSelection() throws {
        let controller = makeController(RichText("Hello there"))
        controller.textView.selectedRange = NSRange(location: 0, length: 5)
        controller.toggle(\.bold)
        controller.setColor("#D02020")
        XCTAssertTrue(controller.currentStyle.bold)
        XCTAssertEqual(controller.richText.runs(in: 0..<11).map(\.range), [0..<5, 5..<11])
        XCTAssertEqual(controller.textView.selectedRange, NSRange(location: 0, length: 5))
        let font = try XCTUnwrap(controller.textView.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        controller.toggle(\.bold)
        XCTAssertFalse(controller.richText.styles[0].bold)
    }

    func testTypingWithAStyleTurnedOn() {
        let controller = makeController(RichText("Hi "))
        controller.toggle(\.italic)
        controller.textView.insertText("you")
        settle()
        XCTAssertEqual(controller.richText.text, "Hi you")
        XCTAssertEqual(controller.richText.styles.map(\.italic), [false, false, false, true, true, true])
        controller.toggle(\.italic)
        controller.textView.insertText("!")
        XCTAssertEqual(controller.finish().styles.last?.italic, false)
    }

    func testListContinuesAndEnds() {
        let controller = makeController(RichText())
        controller.toggleList(.number)
        controller.textView.insertText("one")
        XCTAssertTrue(controller.textView(controller.textView, shouldChangeTextIn: NSRange(location: 3, length: 0), replacementText: "\n"))
        controller.textView.insertText("\n")
        settle()
        XCTAssertEqual(controller.richText.listNumbers, [1, 2])
        // Return on the empty second item ends the list instead of adding a line.
        XCTAssertFalse(controller.textView(controller.textView, shouldChangeTextIn: NSRange(location: 4, length: 0), replacementText: "\n"))
        XCTAssertEqual(controller.richText.listNumbers, [1, nil])
        XCTAssertEqual(controller.richText.text, "one\n")
    }

    func testDeleteAtTheStartOfAnItemRemovesItsBullet() {
        var text = RichText("one\ntwo")
        text.updateParagraphs(in: NSRange(location: 0, length: 7)) { $0.list = .bullet }
        let controller = makeController(text)
        controller.textView.selectedRange = NSRange(location: 4, length: 0)
        controller.textView.deleteBackward()
        settle()
        XCTAssertEqual(controller.richText.text, "one\ntwo")
        XCTAssertEqual(controller.richText.paragraphs.map(\.list), [.bullet, .none])
        controller.textView.deleteBackward()
        settle()
        XCTAssertEqual(controller.richText.text, "onetwo")
        XCTAssertEqual(controller.richText.paragraphs.map(\.list), [.bullet])
    }

    /// The bullets are drawn in front of the cursor position at the start of each line.
    func testListLinesLeaveRoomForTheirBulletsEvenWhenEmpty() {
        let controller = makeController(RichText())
        let view = controller.textView
        let before = view.caretRect(for: view.beginningOfDocument).minX
        controller.toggleList(.bullet)
        settle()
        XCTAssertEqual(
            view.caretRect(for: view.beginningOfDocument).minX - before,
            RichTextEditorController.listIndent, accuracy: 1
        )
        view.insertText("one")
        view.insertText("\n")
        settle()
        XCTAssertEqual(
            view.caretRect(for: view.endOfDocument).minX - before,
            RichTextEditorController.listIndent, accuracy: 1
        )
        XCTAssertGreaterThan(
            view.caretRect(for: view.endOfDocument).minY,
            view.caretRect(for: view.beginningOfDocument).minY
        )
    }

    func testUndoAndRedoFormatting() {
        let controller = makeController(RichText("Hello"))
        controller.textView.selectedRange = NSRange(location: 0, length: 5)
        controller.toggle(\.bold)
        controller.textView.undoManager?.undo()
        XCTAssertTrue(controller.richText.isPlain)
        controller.textView.undoManager?.redo()
        XCTAssertTrue(controller.richText.styles.allSatisfy(\.bold))
    }
}
