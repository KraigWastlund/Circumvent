import XCTest
@testable import Circumvent

final class MessageEffectTests: XCTestCase {
    private func data(_ extra: [String: Any]) -> [String: Any] {
        ["senderId": "alice", "type": "text", "text": "Hi", "createdAt": Date()].merging(extra) { _, new in new }
    }

    private func mapped(_ extra: [String: Any]) -> Message? {
        FirestoreMapper.message(id: "m1", chatId: "c1", data: data(extra))
    }

    /// Shared with Android and the Firestore rules.
    func testStoredValues() {
        XCTAssertEqual(MessageEffect.field, "celebration")
        XCTAssertEqual(MessageEffect.allCases.map(\.rawValue), [
            "confetti", "balloons", "fireworks", "boom", "hearts", "kiss", "lasers", "disco",
            "shout", "slam", "snow", "stars", "spotlight", "invisibleInk"
        ])
        XCTAssertEqual(MessageEffect.Group.allCases.flatMap(\.effects), MessageEffect.allCases)
    }

    func testReadsTheEffectOfTextMessagesOnly() {
        for effect in MessageEffect.allCases {
            XCTAssertEqual(mapped(["celebration": effect.rawValue])?.effect, effect)
        }
        XCTAssertNil(mapped([:])?.effect)
        XCTAssertNil(mapped(["celebration": 3])?.effect)
        // From a newer version: the plain message.
        XCTAssertEqual(mapped(["celebration": "tornado"])?.text, "Hi")
        XCTAssertNil(mapped(["celebration": "tornado"])?.effect)
        XCTAssertNil(mapped(["type": "image", "celebration": "boom"])?.effect)
        XCTAssertNil(mapped(["deleted": true, "celebration": "boom"])?.effect)
        XCTAssertTrue(MessageDeletion.clearedFields.contains(MessageEffect.field))
    }

    func testEveryEffectHasItsOwnSymbolAndHint() {
        XCTAssertEqual(Set(MessageEffect.allCases.map(\.emoji)).count, MessageEffect.allCases.count)
        XCTAssertEqual(MessageEffect.balloons.spokenHint, "Has Balloons effect, double tap to play")
        XCTAssertEqual(
            MessageEffect.invisibleInk.spokenHint, "Has Invisible Ink effect, double tap to show or hide the message"
        )
    }

    func testPreviewsUseThePlainText() throws {
        let message = try XCTUnwrap(mapped(["celebration": "confetti"]))
        XCTAssertEqual(MessageHelpers.previewText(for: message), "Hi")
    }

    func testChangingOnlyTheEffectIsAnEdit() throws {
        let message = try XCTUnwrap(mapped(["celebration": "confetti"]))
        let text = MessageHelpers.richText(for: message)
        XCTAssertNil(MessageEditing.textToSave(text, effect: .confetti, for: message))
        XCTAssertEqual(MessageEditing.textToSave(text, effect: .snow, for: message), text)
        XCTAssertEqual(MessageEditing.textToSave(text, effect: nil, for: message), text)
        XCTAssertNil(MessageEditing.textToSave(RichText(" "), effect: .snow, for: message))
    }

    func testDraftKeepsItsEffect() throws {
        let draft = MessageDraft(RichText("Hi"), effect: .stars)
        XCTAssertEqual(try JSONDecoder().decode(MessageDraft.self, from: JSONEncoder().encode(draft)), draft)
        // Saved by a version from before effects.
        let old = Data(#"{"text":"Hi","restoredReplyIds":[]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(MessageDraft.self, from: old).effect)
    }

    func testQuoteDoesNotGiveAwayInvisibleInk() throws {
        let message = try XCTUnwrap(mapped(["celebration": "invisibleInk"]))
        func quote(isHidden: Bool) -> String {
            MessageReply.quote(of: message, senderName: "Alice", senderColorHex: nil, isHidden: isHidden).text
        }
        XCTAssertEqual(quote(isHidden: true), MessageEffect.hiddenLabel)
        XCTAssertEqual(quote(isHidden: false), "Hi")
    }
}

@MainActor
final class MessageEffectPlayerTests: XCTestCase {
    private let read = Date(timeIntervalSince1970: 1000)
    private var player: MessageEffectPlayer!

    override func setUp() async throws {
        player = MessageEffectPlayer()
    }

    private func show(_ id: String, _ effect: MessageEffect = .confetti, at offset: TimeInterval) {
        player.messageShown(id, effect: effect, createdAt: read.addingTimeInterval(offset))
    }

    func testPlaysNewMessagesOnce() {
        player.opened(readAt: read)
        show("old", at: -5)
        XCTAssertNil(player.current)
        show("new", at: 5)
        XCTAssertEqual(player.current?.messageId, "new")
        player.stop()
        // Scrolled away and back.
        player.messageHidden("new")
        show("new", at: 5)
        XCTAssertNil(player.current)
    }

    /// Sending doesn't mark the chat read, so the time it was read can be before own messages.
    func testOwnMessagesFromAnEarlierVisitDontPlayAgain() {
        func showOwn(_ id: String, at offset: TimeInterval) {
            player.messageShown(id, effect: .confetti, createdAt: read.addingTimeInterval(offset), senderId: "me")
        }
        showOwn("loadedFirst", at: 5)
        player.opened(readAt: read, currentUid: "me", now: read.addingTimeInterval(20))
        showOwn("scrolledTo", at: 6)
        XCTAssertNil(player.current)
        // Sent now, and the server's time for it is a little earlier than this phone's.
        player.isPaused = true
        showOwn("sent", at: 21)
        showOwn("sent", at: 19)
        player.isPaused = false
        XCTAssertEqual(player.current?.messageId, "sent")
    }

    func testWaitsUntilItIsKnownWhatWasRead() {
        show("old", at: -5)
        show("new", at: 5)
        XCTAssertNil(player.current)
        player.opened(readAt: read)
        XCTAssertEqual(player.current?.messageId, "new")
        // Coming back to the app doesn't make anything old again.
        player.stop()
        player.opened(readAt: read.addingTimeInterval(100))
        show("later", at: 50)
        XCTAssertEqual(player.current?.messageId, "later")
    }

    func testWaitsWhileTheAppIsAway() {
        player.opened(readAt: nil)
        player.isPaused = true
        show("new", at: 5)
        XCTAssertNil(player.current)
        player.isPaused = false
        XCTAssertEqual(player.current?.messageId, "new")
    }

    func testPlaysOnlyTheNewestOfManyOneAfterAnother() async throws {
        for index in 1...5 { show("m\(index)", .slam, at: Double(index)) }
        player.opened(readAt: read)
        var played: [String] = []
        let end = Date().addingTimeInterval(8)
        while Date() < end, let current = player.current {
            if played.last != current.messageId { played.append(current.messageId) }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(played, ["m3", "m4", "m5"])
        XCTAssertEqual(Set(player.bubblePlays.keys), ["m3", "m4", "m5"])
    }

    func testHoldLetsASheetCloseFirst() async throws {
        player.opened(readAt: read)
        player.hold(for: .milliseconds(100))
        show("new", at: 5)
        XCTAssertNil(player.current)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(player.current?.messageId, "new")
    }

    func testTapPlaysAgainAndEndsSpotlight() {
        player.opened(readAt: read)
        player.tapped("old", effect: .boom)
        let first = player.current
        XCTAssertEqual(first?.effect, .boom)
        player.tapped("old", effect: .boom)
        XCTAssertNotEqual(player.current, first)
        player.tapped("lit", effect: .spotlight)
        XCTAssertEqual(player.current?.effect, .spotlight)
        player.tapped("lit", effect: .spotlight)
        XCTAssertNil(player.current)
    }

    func testInvisibleInkOnlyShowsWhenTapped() {
        let message = Message(id: "ink", chatId: "c", senderId: "a", type: .text, text: "Hi", effect: .invisibleInk, createdAt: read)
        player.opened(readAt: nil)
        show("ink", .invisibleInk, at: 5)
        XCTAssertNil(player.current)
        XCTAssertTrue(player.isHidden(message))
        player.tapped("ink", effect: .invisibleInk)
        XCTAssertFalse(player.isHidden(message))
        player.tapped("ink", effect: .invisibleInk)
        XCTAssertTrue(player.isHidden(message))
    }
}
