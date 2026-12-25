import FirebaseFirestore
import SwiftUI
import XCTest
@testable import Circumvent

final class MessageMentionsTests: XCTestCase {
    private let ann = MentionCandidate(uid: "ann", name: "Ann")
    private let annSmith = MentionCandidate(uid: "smith", name: "Ann Smith")
    private let zoe = MentionCandidate(uid: "zoe", name: "Zoë Annis")

    private func query(_ text: String, cursor: Int? = nil) -> MessageMentions.Query? {
        MessageMentions.query(in: text, selection: NSRange(location: cursor ?? text.utf16.count, length: 0))
    }

    private func found(_ text: String, _ names: [String]) -> [String] {
        MessageMentions.ranges(in: text, names: names).map { (text as NSString).substring(with: NSRange($0)) }
    }

    // MARK: Typing

    func testQueryIsFromTheAtToTheCursor() {
        XCTAssertEqual(query("@"), .init(range: NSRange(location: 0, length: 1), text: ""))
        XCTAssertEqual(query("😂 hi @An"), .init(range: NSRange(location: 6, length: 3), text: "An"))
        XCTAssertEqual(query("(@Ann Sm")?.text, "Ann Sm")
        XCTAssertEqual(query("@Ann there", cursor: 3)?.text, "An")
    }

    func testNoQueryOutsideAMention() {
        XCTAssertNil(query(""))
        XCTAssertNil(query("hello"))
        XCTAssertNil(query("me@example"))
        XCTAssertNil(query("@Ann\nhi"))
        XCTAssertNil(query("hi @Ann", cursor: 2))
        XCTAssertNil(query("@" + String(repeating: "a", count: 60)))
        XCTAssertNil(MessageMentions.query(in: "@Ann", selection: NSRange(location: 1, length: 2)))
        XCTAssertNil(query("@", cursor: 5))
    }

    func testSuggestionsMatchTheStartOfAnyWord() {
        let people = [zoe, ann, annSmith]
        func names(_ typed: String) -> [String] {
            MessageMentions.suggestions(for: query("@" + typed), people: people).map(\.uid)
        }
        XCTAssertEqual(names(""), ["zoe", "ann", "smith"])
        XCTAssertEqual(names("ann"), ["ann", "smith", "zoe"])
        XCTAssertEqual(names("zoe"), ["zoe"])
        XCTAssertEqual(names("Ann "), ["smith"])
        XCTAssertEqual(names("nn"), [])
        XCTAssertEqual(MessageMentions.suggestions(for: nil, people: people), [])
    }

    func testSuggestsNamesTypedWithoutAnAt() {
        let brenda = MentionCandidate(uid: "brenda", name: "Mom", otherNames: ["Brenda Lee"], firstName: "Brenda")
        let people = [annSmith, brenda]
        func typed(_ text: String, plain: Set<String> = []) -> MessageMentions.Query? {
            MessageMentions.query(
                in: text, selection: NSRange(location: text.utf16.count, length: 0), people: people, plain: plain
            )
        }
        func names(_ text: String) -> [String] {
            MessageMentions.suggestions(for: typed(text), people: people).map(\.uid)
        }
        XCTAssertEqual(typed("Hi bre"), .init(range: NSRange(location: 3, length: 3), text: "bre", hasAt: false))
        XCTAssertEqual(names("Hi bre"), ["brenda"])
        XCTAssertEqual(names("ask Ann Sm"), ["smith"])
        XCTAssertEqual(names("@Mom and ann"), ["smith"])
        XCTAssertEqual(names("@bre"), ["brenda"])
        XCTAssertEqual(names("@lee"), ["brenda"])
        // Too short, later words, inside words and addresses, and names that are complete.
        for text in ["Hi br", "smi", "abre", "x.com/bre", "#bre", "Hi bre ", "Brenda", "Mom", "Brenda Lee"] {
            XCTAssertEqual(names(text), [], text)
        }
        XCTAssertNil(typed("Ann", plain: ["ann"]))
    }

    // MARK: Finding

    func testFindsNamesAfterAnAt() {
        XCTAssertEqual(found("😂 @Ann, @ann smith's and @Annie", ["Ann", "Ann Smith"]), ["@Ann", "@ann smith"])
        XCTAssertEqual(found("me@Ann @ Annie", ["Ann", ""]), [])
        XCTAssertEqual(found("see https://example.com/@Ann", ["Ann"]), [])
        XCTAssertEqual(found("@Ann@Ann", ["Ann"]), ["@Ann"])
    }

    func testMentionedPeople() {
        let twin = MentionCandidate(uid: "twin", name: "ann ")
        XCTAssertEqual(
            MessageMentions.mentioned(in: "@ann and @Ann Smith", people: [ann, annSmith, zoe, twin]),
            ["ann": "ann", "twin": "ann", "smith": "Ann Smith"]
        )
        XCTAssertEqual(MessageMentions.mentioned(in: "@Ann Smith", people: [ann, annSmith]), ["smith": "Ann Smith"])
        XCTAssertEqual(MessageMentions.mentioned(in: "Hi Anna", people: [ann]), [:])
    }

    func testFindsNamesWithoutAnAt() {
        XCTAssertEqual(found("ann's dog, (Ann) and ANN.", ["Ann"]), ["ann", "Ann", "ANN"])
        XCTAssertEqual(found("Ann Smith and Ann", ["Ann", "Ann Smith"]), ["Ann Smith", "Ann"])
        XCTAssertEqual(found("Ann-Marie Mary-Ann #ann ann@example.com https://example.com/ann annie", ["Ann"]), [])
        XCTAssertEqual(found("A cat", ["A"]), [])
        XCTAssertEqual(found("Will you ask @Will?", ["Will"]), ["@Will"])
    }

    func testMentionsByEveryNameSomeoneHas() {
        let profile = PublicProfile(
            uid: "b", displayName: "Brenda Lee", chatDisplayName: "The Boss", avatarColor: "#2E6150", updatedAt: Date()
        )
        let boss = MentionCandidate(profile: profile, shownName: "Mom")
        XCTAssertEqual(boss.allNames, ["Mom", "The Boss", "Brenda Lee", "Brenda"])
        for name in ["mom", "The Boss", "brenda lee", "Brenda"] {
            XCTAssertEqual(MessageMentions.mentioned(in: "Hi \(name)!", people: [boss]), ["b": name])
            XCTAssertEqual(MessageMentions.mentioned(in: "Hi @\(name)!", people: [boss]), ["b": name])
        }
        XCTAssertEqual(MessageMentions.mentioned(in: "the lee", people: [boss]), [:])
    }

    func testFirstNameOfSeveralPeopleMentionsNobody() {
        let smith = MentionCandidate(uid: "smith", name: "Ann Smith", firstName: "Ann")
        let lee = MentionCandidate(uid: "lee", name: "Ann Lee", firstName: "Ann")
        XCTAssertEqual(MessageMentions.mentioned(in: "Hi Ann", people: [smith]), ["smith": "Ann"])
        XCTAssertEqual(MessageMentions.mentioned(in: "Hi Ann", people: [smith, lee]), [:])
        XCTAssertEqual(MessageMentions.mentioned(in: "Hi Ann Lee", people: [smith, lee]), ["lee": "Ann Lee"])
        // Someone who is just called Ann.
        XCTAssertEqual(MessageMentions.mentioned(in: "Hi Ann", people: [smith, lee, ann]), ["ann": "Ann"])
    }

    func testNamesKeptAsPlainText() {
        func mentioned(_ text: String, _ plain: Set<String>) -> [String: String] {
            MessageMentions.mentioned(in: text, people: [ann], plain: plain)
        }
        XCTAssertEqual(mentioned("Ann", ["ann"]), [:])
        XCTAssertEqual(mentioned("Ann, @Ann", ["ann"]), ["ann": "Ann"])
        XCTAssertEqual(mentioned("Ann, @Ann", ["ann", "@ann"]), [:])

        func kept(_ text: String, cursor: Int? = nil) -> Set<String> {
            MessageMentions.stillPlain(["ann"], in: text, cursor: cursor ?? text.utf16.count)
        }
        XCTAssertEqual(kept("Hi Ann there"), ["ann"])
        XCTAssertEqual(kept("Hi A"), ["ann"])
        XCTAssertEqual(kept("Hi "), [])
        XCTAssertEqual(kept("Hi A", cursor: 1), [])
        XCTAssertEqual(kept(""), [])
    }

    func testMapperReadsMentionsAndSkipsWhatIsNotAName() {
        var data: [String: Any] = [
            "senderId": "a", "type": "text", "text": "@Ann", "createdAt": Timestamp(date: Date()),
            "mentions": ["ann": "Ann", "b": 3, "c": ""] as [String: Any]
        ]
        XCTAssertEqual(FirestoreMapper.message(id: "m", chatId: "c", data: data)?.mentions, ["ann": "Ann"])
        data["mentions"] = "Ann"
        XCTAssertEqual(FirestoreMapper.message(id: "m", chatId: "c", data: data)?.mentions, [:])
    }

    // MARK: Showing

    func testMentionsStandOutNextToFormattingAndLinks() {
        var text = RichText("Hi @Ann Smith https://example.com")
        text.updateStyle(in: NSRange(location: 0, length: 7)) { $0.italic = true }
        let shown = FormattedMessageText.attributed(
            text, font: .body, background: (1, 1, 1), textColor: .black,
            mentions: MessageMentions.ranges(in: text.text, names: ["Ann Smith"])
        )
        XCTAssertEqual(String(shown.characters), text.text)
        let marked = shown.runs.filter { $0.swiftUI.backgroundColor != nil }
        XCTAssertEqual(marked.map { String(shown[$0.range].characters) }, ["@Ann", " Smith"])
        XCTAssertEqual(marked.map(\.swiftUI.font), [.body.bold().italic(), .body.bold()])
        let linked = shown.runs.filter { $0.link != nil }
        XCTAssertEqual(linked.map { String(shown[$0.range].characters) }, ["https://example.com"])
    }

    // MARK: Picking

    @MainActor
    private func drainMainQueue() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 1)
    }

    @MainActor
    func testPickingCompletesTheNameInTheMessageBox() {
        let box = ComposerInputView()
        var text = ""
        var query: MessageMentions.Query?
        box.onTextChange = { text = $0 }
        box.onMentionQueryChange = { query = $0 }
        "Hi @an!".forEach { box.textView.insertText(String($0)) }
        box.textView.selectedRange = NSRange(location: 6, length: 0)
        drainMainQueue()
        XCTAssertEqual(query?.text, "an")

        box.insertMention("Ann Smith")
        drainMainQueue()
        XCTAssertEqual(text, "Hi @Ann Smith !")
        XCTAssertEqual(box.textView.selectedRange, NSRange(location: 14, length: 0))
        XCTAssertEqual(MessageMentions.suggestions(for: query, people: [ann, annSmith]), [])

        XCTAssertEqual(box.takeText(), "Hi @Ann Smith !")
        drainMainQueue()
        XCTAssertNil(query)
    }

    @MainActor
    func testPickingANameTypedWithoutAnAt() {
        let box = ComposerInputView()
        box.mentionPeople = [annSmith]
        var query: MessageMentions.Query?
        box.onMentionQueryChange = { query = $0 }
        box.textView.insertText("Hi ann")
        drainMainQueue()
        XCTAssertEqual(query?.text, "ann")
        box.insertMention("Ann Smith")
        drainMainQueue()
        XCTAssertEqual(box.textView.text, "Hi @Ann Smith ")
        XCTAssertNil(query.flatMap { MessageMentions.suggestions(for: $0, people: [annSmith]).first })
    }

    @MainActor
    func testANameTypedOutIsHighlightedUntilItIsMadePlain() throws {
        let plain = PlainMentions()
        let highlighter = MentionHighlighter(plain: plain)
        let view = UITextView()
        highlighter.attach(to: view)
        highlighter.people = [ann]
        func type(_ text: String) {
            view.text = text
            view.selectedRange = NSRange(location: text.utf16.count, length: 0)
            highlighter.textChanged()
        }
        type("Hi Ann")
        XCTAssertEqual(highlighter.matches.map(\.range), [3..<6])

        // Backspace, and the letter typed again.
        highlighter.willChange(NSRange(location: 5, length: 1), to: "")
        type("Hi An")
        type("Hi Ann")
        XCTAssertEqual(highlighter.matches, [])
        // All of it deleted: starts over.
        type("Hi ")
        type("Hi Ann")
        XCTAssertEqual(highlighter.matches.count, 1)

        var calls = 0
        highlighter.onMadePlain = { calls += 1 }
        highlighter.makePlain(try XCTUnwrap(highlighter.matches.first))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(highlighter.matches, [])
        XCTAssertEqual(MessageMentions.mentioned(in: "Hi Ann", people: [ann], plain: plain.keys), [:])
        type("Hi Ann and @Ann")
        XCTAssertEqual(highlighter.matches.map(\.range), [11..<15])
        type("")
        XCTAssertEqual(plain.keys, [])
    }

    /// Right after sending a dictated message, a picked name must not be taken for late dictation.
    @MainActor
    func testPickingTheSameNameRightAfterSendingStays() {
        let box = ComposerInputView()
        box.textView.insertText("@Ann Smith")
        _ = box.takeText()
        box.textView.insertText("@")
        box.insertMention("Ann Smith")
        drainMainQueue()
        XCTAssertEqual(box.textView.text, "@Ann Smith ")
    }

    @MainActor
    func testPickingKeepsFormattingInTheAdvancedEditor() {
        var draft = RichText("Hi @an")
        draft.updateStyle(in: NSRange(location: 0, length: 2)) { $0.bold = true }
        let controller = RichTextEditorController(draft)
        _ = controller.textView
        drainMainQueue()
        XCTAssertEqual(controller.mentionQuery?.text, "an")
        controller.insertMention("Ann Smith")
        drainMainQueue()
        let result = controller.finish()
        XCTAssertEqual(result.text, "Hi @Ann Smith ")
        XCTAssertEqual(result.styles.map(\.bold), Array(repeating: true, count: 2) + Array(repeating: false, count: 12))
    }
}
