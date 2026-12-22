import XCTest
@testable import Circumvent

final class MappingAndSessionTests: XCTestCase {
    func testChatMappingKeepsM2Fields() {
        let created = Date(timeIntervalSince1970: 10)
        let updated = Date(timeIntervalSince1970: 20)
        let chat = FirestoreMapper.chat(id: "alice_bob", data: [
            "memberIds": ["alice", "bob"],
            "memberPhones": ["alice": "+15550100100", "bob": "+15550100101"],
            "isGroup": false,
            "dmKey": "alice_bob",
            "createdBy": "alice",
            "createdAt": created,
            "updatedAt": updated,
            "lastMessageText": "Hi",
            "lastMessageSenderId": "bob",
            "lastMessageAt": updated,
            "typingAt": ["bob": updated],
            "lastReadAt": ["alice": updated],
            "mutedBy": ["alice": true]
        ])

        XCTAssertEqual(chat?.id, "alice_bob")
        XCTAssertEqual(chat?.lastMessageSenderId, "bob")
        XCTAssertEqual(chat?.typingUserIds, ["bob"])
        XCTAssertEqual(chat?.lastReadAt["alice"], updated)
        XCTAssertEqual(chat?.mutedBy["alice"], true)
        XCTAssertEqual(chat?.memberPhones["bob"], "+15550100101")
    }

    func testMessageAndProfileMapping() {
        let created = Date(timeIntervalSince1970: 30)
        let message = FirestoreMapper.message(id: "m1", chatId: "c1", data: [
            "senderId": "alice",
            "type": "text",
            "text": "Hello",
            "createdAt": created,
            "reactions": ["bob": "heart"],
            "readBy": ["bob": created]
        ])
        XCTAssertEqual(message?.text, "Hello")
        XCTAssertEqual(message?.tapbacks["bob"], .heart)
        XCTAssertEqual(message?.readReceipts.first?.userId, "bob")

        let profile = FirestoreMapper.userProfile(id: "alice", data: [
            "uid": "alice",
            "phoneNumber": "+15550100100",
            "displayName": "Alice",
            "avatarColor": "#2E6150",
            "fcmTokens": ["ios": "token-1"],
            "createdAt": created,
            "updatedAt": created
        ])
        XCTAssertEqual(profile?.displayName, "Alice")
        XCTAssertEqual(profile?.fcmTokens["ios"], "token-1")
        XCTAssertEqual(profile?.initials, "A")

        let lookup = FirestoreMapper.phoneLookup(e164: "+15550100100", data: [
            "uid": "alice",
            "displayName": "Alice"
        ])
        XCTAssertEqual(lookup?.uid, "alice")
    }

    func testRelativeTimestamps() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(RelativeTimestamp.string(from: now.addingTimeInterval(-10), now: now), "Just now")
        XCTAssertEqual(RelativeTimestamp.string(from: now.addingTimeInterval(-120), now: now), "2m")
    }

    func testIncompleteDocumentsAreRejected() {
        XCTAssertNil(FirestoreMapper.chat(id: "x", data: ["memberIds": ["a"]]))
        XCTAssertNil(FirestoreMapper.message(id: "m", chatId: "c", data: ["senderId": "a"]))
        XCTAssertNil(FirestoreMapper.userProfile(id: "a", data: ["displayName": "A"]))
        XCTAssertNil(FirestoreMapper.phoneLookup(e164: "+15550100100", data: ["uid": "a"]))
    }
}
