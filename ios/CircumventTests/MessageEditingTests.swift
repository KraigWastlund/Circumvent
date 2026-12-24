import XCTest
@testable import Circumvent

final class MessageEditingTests: XCTestCase {
    private let created = Date(timeIntervalSince1970: 1_000)

    private func message(
        _ id: String = "m1",
        from sender: String = "alice",
        type: MessageType = .text,
        text: String? = "Helo",
        deleted: Bool = false
    ) -> Message {
        Message(id: id, chatId: "c1", senderId: sender, type: type, text: text,
                createdAt: created, isDeleted: deleted)
    }

    func testOnlySenderCanEdit() {
        XCTAssertTrue(MessageEditing.canEdit(message(), currentUid: "alice"))
        XCTAssertFalse(MessageEditing.canEdit(message(), currentUid: "bob"))
        XCTAssertFalse(MessageEditing.canEdit(message(), currentUid: nil))
        XCTAssertFalse(MessageEditing.canEdit(message(from: ""), currentUid: ""))
    }

    func testOnlyLiveTextMessagesCanBeEdited() {
        XCTAssertFalse(MessageEditing.canEdit(message(deleted: true), currentUid: "alice"))
        for type in [MessageType.image, .video, .audio, .memberAdded] {
            XCTAssertFalse(MessageEditing.canEdit(message(type: type), currentUid: "alice"), type.rawValue)
        }
    }

    func testTextToSaveTrimsAndSkipsBlankUnchangedOrTooLong() {
        let original = message(text: "Hello")
        func save(_ text: String) -> String? { MessageEditing.textToSave(RichText(text), effect: nil, for: original)?.text }
        XCTAssertEqual(save("  Hello there\n"), "Hello there")
        XCTAssertNil(save(" \n "))
        XCTAssertNil(save("Hello "))
        XCTAssertNotNil(save(String(repeating: "a", count: 4000)))
        XCTAssertNil(save(String(repeating: "a", count: 4001)))
    }

    func testChatPreviewChangesOnlyForLatestMessage() {
        let first = message("m1")
        let last = message("m2")
        let added = message("s1", from: "system", type: .memberAdded, text: "Kraig added Logan")
        let messages = [first, last, added]
        XCTAssertNil(MessageEditing.chatPreviewAfterEditing(first, newText: "Hi", messages: messages))
        XCTAssertEqual(MessageEditing.chatPreviewAfterEditing(last, newText: "Hi", messages: messages), "Hi")
        let long = String(repeating: "a", count: 500)
        XCTAssertEqual(MessageEditing.chatPreviewAfterEditing(last, newText: long, messages: messages)?.count, 280)
    }

    func testMapperReadsEditedAt() {
        let editedAt = Date(timeIntervalSince1970: 2_000)
        var data: [String: Any] = ["senderId": "alice", "type": "text", "text": "Hello", "createdAt": created]
        XCTAssertEqual(FirestoreMapper.message(id: "m1", chatId: "c1", data: data)?.isEdited, false)

        data["editedAt"] = editedAt
        let edited = FirestoreMapper.message(id: "m1", chatId: "c1", data: data)
        XCTAssertEqual(edited?.editedAt, editedAt)
        XCTAssertEqual(edited?.isEdited, true)
        XCTAssertEqual(edited?.createdAt, created)

        data["deleted"] = true
        XCTAssertEqual(FirestoreMapper.message(id: "m1", chatId: "c1", data: data)?.isEdited, false)
    }

    func testDeletingClearsTheEditedMark() {
        XCTAssertTrue(MessageDeletion.clearedFields.contains("editedAt"))
        XCTAssertTrue(MessageDeletion.clearedFields.contains("formatting"))
    }
}
