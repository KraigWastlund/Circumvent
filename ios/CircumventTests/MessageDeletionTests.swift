import XCTest
@testable import Circumvent

final class MessageDeletionTests: XCTestCase {
    private let created = Date(timeIntervalSince1970: 1_000)

    private func text(_ id: String, from sender: String, at seconds: TimeInterval = 1_000) -> Message {
        Message(id: id, chatId: "c1", senderId: sender, type: .text, text: "Hi \(id)",
                createdAt: Date(timeIntervalSince1970: seconds))
    }

    private func photo(_ id: String, from sender: String) -> Message {
        Message(
            id: id,
            chatId: "c1",
            senderId: sender,
            type: .image,
            mediaPath: "chats/c1/media/\(sender)/\(id).jpg",
            thumbnailPath: "chats/c1/media/\(sender)/\(id)_thumb.jpg",
            createdAt: created,
            tapbacks: ["bob": .heart]
        )
    }

    private func tombstone(_ id: String, from sender: String, deletedAt: Date? = Date(timeIntervalSince1970: 2_000)) -> Message {
        Message(id: id, chatId: "c1", senderId: sender, type: .text, createdAt: created,
                isDeleted: true, deletedAt: deletedAt, deletedBy: sender)
    }

    // MARK: - Permissions

    func testOnlySenderCanDeleteTheirOwnLiveMessage() {
        XCTAssertTrue(MessageDeletion.canDelete(text("m1", from: "alice"), currentUid: "alice"))
        XCTAssertTrue(MessageDeletion.canDelete(photo("p1", from: "alice"), currentUid: "alice"))
        XCTAssertFalse(MessageDeletion.canDelete(text("m1", from: "alice"), currentUid: "bob"))
        XCTAssertFalse(MessageDeletion.canDelete(photo("p1", from: "alice"), currentUid: "bob"))
        XCTAssertFalse(MessageDeletion.canDelete(text("m1", from: "alice"), currentUid: nil))
        XCTAssertFalse(MessageDeletion.canDelete(text("m1", from: ""), currentUid: ""))
    }

    func testDeletedMessagesCannotBeDeletedAgainOrReactedTo() {
        let dead = tombstone("m1", from: "alice")
        XCTAssertFalse(MessageDeletion.canDelete(dead, currentUid: "alice"))
        XCTAssertFalse(MessageDeletion.canReact(to: dead))
        XCTAssertTrue(MessageDeletion.canReact(to: text("m2", from: "bob")))
    }

    // MARK: - Tombstone copy

    func testTombstoneNamesTheDeleter() {
        let dead = tombstone("m1", from: "kraig")
        XCTAssertEqual(MessageDeletion.tombstoneText(for: dead, names: ["kraig": "Kraig"]), "Message deleted by Kraig")
    }

    func testTombstoneFallsBackWhenNameUnknownOrBlank() {
        let dead = tombstone("m1", from: "kraig")
        XCTAssertEqual(MessageDeletion.tombstoneText(for: dead, names: [:]), "Message deleted")
        XCTAssertEqual(MessageDeletion.tombstoneText(for: dead, names: ["kraig": "  "]), "Message deleted")
    }

    func testTombstoneUsesSenderWhenDeletedByMissing() {
        var dead = tombstone("m1", from: "kraig")
        dead.deletedBy = nil
        XCTAssertEqual(MessageDeletion.tombstoneText(for: dead, names: ["kraig": "Kraig"]), "Message deleted by Kraig")
    }

    func testTombstoneTimeShowsDeletionTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let deletedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let dead = tombstone("m1", from: "kraig", deletedAt: deletedAt)
        let time = deletedAt.formatted(date: .omitted, time: .shortened)

        XCTAssertEqual(
            MessageDeletion.tombstoneTimeText(for: dead, now: deletedAt.addingTimeInterval(60), calendar: calendar),
            "Deleted \(time)"
        )
        let later = MessageDeletion.tombstoneTimeText(
            for: dead, now: deletedAt.addingTimeInterval(60 * 60 * 24 * 3), calendar: calendar
        )
        XCTAssertEqual(later, "Deleted \(deletedAt.formatted(date: .abbreviated, time: .omitted)), \(time)")
    }

    func testTombstoneTimeFallsBackToSendTimeWhileServerTimestampPending() {
        let dead = tombstone("m1", from: "kraig", deletedAt: nil)
        let time = created.formatted(date: .omitted, time: .shortened)
        XCTAssertTrue(MessageDeletion.tombstoneTimeText(for: dead, now: created).hasSuffix(time))
    }

    func testPreviewTextForDeletedMessage() {
        XCTAssertEqual(MessageHelpers.previewText(for: tombstone("m1", from: "a")), "Message deleted")
    }

    // MARK: - Chat-list preview

    func testChatPreviewChangesOnlyWhenDeletingLatestMessage() {
        let first = text("m1", from: "alice", at: 1)
        let last = text("m2", from: "alice", at: 2)
        let messages = [first, last]
        XCTAssertEqual(
            MessageDeletion.chatPreviewAfterDeleting(last, messages: messages, deleterName: "Alice"),
            "Message deleted by Alice"
        )
        XCTAssertNil(MessageDeletion.chatPreviewAfterDeleting(first, messages: messages, deleterName: "Alice"))
        XCTAssertEqual(
            MessageDeletion.chatPreviewAfterDeleting(last, messages: messages, deleterName: nil),
            "Message deleted"
        )
    }

    // MARK: - What a deletion writes / removes

    func testClearedFieldsCoverAllContentAndKeepTombstoneFields() {
        let cleared = Set(MessageDeletion.clearedFields)
        for field in ["text", "mediaPath", "thumbnailPath", "contentType", "width", "height",
                      "durationSeconds", "sizeBytes", "waveform", "replyTo", "mentions", "reactions", "tapbacks", "readBy"] {
            XCTAssertTrue(cleared.contains(field), field)
        }
        XCTAssertTrue(cleared.isDisjoint(with: MessageDeletion.tombstoneFields))
    }

    func testStoragePathsAreMediaAndThumbnailInSendersFolderOnly() {
        XCTAssertEqual(
            MessageDeletion.storagePathsToDelete(for: photo("p1", from: "alice")),
            ["chats/c1/media/alice/p1.jpg", "chats/c1/media/alice/p1_thumb.jpg"]
        )
        XCTAssertEqual(MessageDeletion.storagePathsToDelete(for: text("m1", from: "alice")), [])

        var foreign = photo("p2", from: "alice")
        foreign.mediaPath = "chats/c1/media/bob/p2.jpg"
        foreign.thumbnailPath = "chats/other/media/alice/p2_thumb.jpg"
        XCTAssertEqual(MessageDeletion.storagePathsToDelete(for: foreign), [])

        var nested = photo("p3", from: "alice")
        nested.mediaPath = "chats/c1/media/alice/sub/p3.jpg"
        nested.thumbnailPath = nil
        XCTAssertEqual(MessageDeletion.storagePathsToDelete(for: nested), [])
    }

    // MARK: - Model / mapping

    func testDeletedMediaIsNotMediaAndHasNoPreview() {
        var dead = photo("p1", from: "alice")
        dead.isDeleted = true
        XCTAssertFalse(dead.isMedia)
        XCTAssertNil(dead.previewImagePath)
        XCTAssertNil(MediaViewerTarget(message: dead))
    }

    func testMapperReadsTombstoneAndIgnoresLingeringContent() {
        let deletedAt = Date(timeIntervalSince1970: 2_000)
        let message = FirestoreMapper.message(id: "m1", chatId: "c1", data: [
            "senderId": "alice",
            "type": "image",
            "createdAt": created,
            "deleted": true,
            "deletedAt": deletedAt,
            "deletedBy": "alice",
            "mediaPath": "chats/c1/media/alice/m1.jpg",
            "text": "should not show",
            "reactions": ["bob": "heart"],
            "readBy": ["bob": deletedAt]
        ])
        XCTAssertEqual(message?.isDeleted, true)
        XCTAssertEqual(message?.deletedAt, deletedAt)
        XCTAssertEqual(message?.deletedBy, "alice")
        XCTAssertEqual(message?.type, .image)
        XCTAssertNil(message?.text)
        XCTAssertNil(message?.mediaPath)
        XCTAssertEqual(message?.tapbacks, [:])
        XCTAssertEqual(message?.readReceipts, [])
    }

    func testMapperLiveMessageIsNotDeleted() {
        let message = FirestoreMapper.message(id: "m1", chatId: "c1", data: [
            "senderId": "alice", "type": "text", "text": "Hi", "createdAt": created
        ])
        XCTAssertEqual(message?.isDeleted, false)
        XCTAssertNil(message?.deletedAt)
    }

    // MARK: - Read receipts and auto-scroll

    func testDeletedLatestOutgoingShowsNoStatusAndStatusMovesToPreviousMessage() {
        let chat = Chat(
            id: "alice_bob",
            memberIds: ["alice", "bob"],
            createdBy: "alice",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 3)
        )
        let live = text("m1", from: "alice", at: 1)
        let dead = tombstone("m2", from: "alice")
        let messages = [live, dead]
        XCTAssertNil(ReadReceiptLogic.statusText(for: dead, messages: messages, chat: chat, currentUid: "alice", names: [:]))
        XCTAssertEqual(
            ReadReceiptLogic.statusText(for: live, messages: messages, chat: chat, currentUid: "alice", names: [:]),
            "Delivered"
        )
    }

    func testTombstoneCountsAsChangedRowForAutoScroll() {
        let before = [text("m1", from: "bob"), photo("p1", from: "alice")]
        var deleted = before[1]
        deleted.isDeleted = true
        deleted.mediaPath = nil
        deleted.thumbnailPath = nil
        deleted.tapbacks = [:]
        let after = [before[0], deleted]
        XCTAssertEqual(ChatAutoScroll.changedIds(old: before, new: after), ["p1"])
    }
}
