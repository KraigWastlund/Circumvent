import XCTest
@testable import Circumvent

final class MessageReplyTests: XCTestCase {
    private let created = Date(timeIntervalSince1970: 1_000)

    private func message(_ type: MessageType, text: String? = nil, gif: GifAttachment? = nil) -> Message {
        Message(
            id: "m1", chatId: "c1", senderId: "alice", type: type, text: text,
            mediaPath: type == .text ? nil : "chats/c1/media/alice/m1.bin",
            thumbnailPath: type == .image || type == .video ? "chats/c1/media/alice/m1_thumb.jpg" : nil,
            gif: gif, createdAt: created
        )
    }

    private func quote(_ original: Message?) -> ReplyQuote {
        MessageReply.quote(of: original, senderName: "Alice", senderColorHex: "#2E6150")
    }

    func testQuotesEveryKindOfMessage() {
        let text = quote(message(.text, text: " See you\n\nat  six "))
        XCTAssertEqual(text.originalId, "m1")
        XCTAssertEqual(text.senderName, "Alice")
        XCTAssertEqual(text.text, "See you at six")
        XCTAssertNil(text.symbol)
        XCTAssertNil(text.thumbnailPath)
        XCTAssertEqual(text.accessibilityLabel, "Reply to Alice: See you at six")

        XCTAssertEqual(quote(message(.image)).text, "Photo")
        XCTAssertEqual(quote(message(.image)).thumbnailPath, "chats/c1/media/alice/m1_thumb.jpg")
        XCTAssertEqual(quote(message(.video)).text, "Video")
        XCTAssertEqual(quote(message(.video)).thumbnailPath, "chats/c1/media/alice/m1_thumb.jpg")
        XCTAssertEqual(quote(message(.audio)).text, "Voice message")
        XCTAssertNil(quote(message(.audio)).thumbnailPath)
        let gif = GifAttachment(url: "https://static.klipy.com/a.gif", width: 1, height: 1)
        XCTAssertEqual(quote(message(.text, text: "GIF", gif: gif)).text, "GIF")
    }

    func testOriginalsNotLoadedAreWatchedUntilTheyAre() {
        func reply(_ id: String, to original: String?) -> Message {
            Message(id: id, chatId: "c1", senderId: "bob", type: .text, text: id, replyToId: original, createdAt: created)
        }
        let ids = MessageReply.originalsNotLoaded([reply("a", to: nil), reply("b", to: "a"), reply("c", to: "old")])
        XCTAssertEqual(ids, ["old"])

        var report: [String: (Message?) -> Void] = [:]
        var stopped: [String] = []
        var changed: [String] = []
        let listen: QuotedOriginals.Listen = { id, onChange in
            report[id] = onChange
            return { stopped.append(id) }
        }
        let quoted = QuotedOriginals()
        quoted.watch(["old", "gone"], listen: listen) { changed.append($0.id) }
        XCTAssertNil(quoted.messages["old"])
        XCTAssertTrue(quoted.missingIds.isEmpty)
        report["old"]?(reply("old", to: nil))
        report["gone"]?(nil)
        XCTAssertEqual(quoted.messages["old"]?.text, "old")
        XCTAssertEqual(quoted.missingIds, ["gone"])
        XCTAssertEqual(changed, ["old"])

        report = [:]
        quoted.watch(["gone"], listen: listen) { _ in }
        XCTAssertEqual(stopped, ["old"])
        XCTAssertTrue(report.isEmpty, "already listening")
    }

    func testLongOriginalIsShortened() {
        let long = quote(message(.text, text: String(repeating: "a", count: 4000)))
        XCTAssertEqual(long.text.count, MessageReply.maxQuoteLength)
    }

    func testDeletedOriginalShowsNoneOfItsContent() {
        var dead = message(.image, text: "secret")
        dead.isDeleted = true
        XCTAssertEqual(quote(dead), ReplyQuote(originalId: "m1", text: "Message deleted"))
        XCTAssertEqual(quote(dead).accessibilityLabel, "Reply. Message deleted")
    }

    func testMissingOriginalCannotBeOpened() {
        XCTAssertEqual(quote(nil), ReplyQuote(text: MessageReply.unavailableLabel))
        XCTAssertNil(quote(nil).originalId)
    }

    func testOnlyLiveMessagesFromPeopleCanBeRepliedTo() {
        for type in [MessageType.text, .image, .video, .audio] {
            XCTAssertTrue(MessageReply.canReply(to: message(type, text: "Hi")))
        }
        XCTAssertFalse(MessageReply.canReply(to: message(.memberAdded, text: "Kraig added Logan")))
        var dead = message(.text)
        dead.isDeleted = true
        XCTAssertFalse(MessageReply.canReply(to: dead))
    }

    func testMapperReadsReplyAndIgnoresBadOrDeletedOnes() {
        func map(_ replyTo: Any?, deleted: Bool = false) -> Message? {
            var data: [String: Any] = ["senderId": "a", "type": "text", "text": "Yes", "createdAt": created]
            data["replyTo"] = replyTo
            if deleted { data["deleted"] = true }
            return FirestoreMapper.message(id: "m2", chatId: "c1", data: data)
        }
        XCTAssertEqual(map("m1")?.replyToId, "m1")
        XCTAssertNil(map(nil)?.replyToId)
        XCTAssertNil(map("a/b")?.replyToId)
        XCTAssertNil(map("")?.replyToId)
        XCTAssertNil(map(7)?.replyToId)
        XCTAssertNil(map("m1", deleted: true)?.replyToId)
    }

    func testMediaDraftCarriesTheReply() {
        var draft = MediaMessageDraft(
            chatId: "c1", senderId: "a", objectId: "m2", kind: .audio, width: nil, height: nil,
            durationSeconds: 2, sizeBytes: 10, hasThumbnail: false
        )
        XCTAssertNil(draft.messageFields()["replyTo"])
        draft.replyToId = "m1"
        XCTAssertEqual(draft.messageFields()["replyTo"] as? String, "m1")
    }
}
