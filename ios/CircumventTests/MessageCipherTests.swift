import CryptoKit
import FirebaseFirestore
import XCTest
@testable import Circumvent

final class MessageCipherTests: XCTestCase {
    /// The key of "chat-1", and text encrypted by the server. The same values are in
    /// `functions/test/messageCrypto.test.ts`.
    private let keyData = Data(base64Encoded: "db5ADIksZ6H1f+TX4vm4GbZ1gbdyDK9Lt1iv0ulGlK4=")!
    private let fromServer = "yy1:Vgw4P1xpgUBrvfCpumV/XRghffnT9wM6WP8fcPNWzrAV4NyDpz4jkQGMF78z"
    private var key: SymmetricKey { SymmetricKey(data: keyData) }

    // MARK: - Cipher

    func testReadsWhatTheServerEncrypted() {
        let master = SymmetricKey(data: Data(0..<32))
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: master, info: Data("yakyak/chat-text/1/chat-1".utf8), outputByteCount: 32
        )
        XCTAssertEqual(derived.withUnsafeBytes { Data($0) }, keyData)
        XCTAssertEqual(MessageCipher.open(fromServer, key: key), "Dinner at 6? 🍕")
    }

    func testReadsBackWhatItWrote() throws {
        // Not a short word: base64 can contain one by chance. It never has a space.
        for text in ["Hi there", "Grüße 👨‍👩‍👧 مرحبا", String(repeating: "a", count: 4000)] {
            let sealed = try MessageCipher.seal(text, key: key)
            XCTAssertTrue(MessageCipher.isSealed(sealed))
            XCTAssertFalse(sealed.contains(text))
            XCTAssertEqual(MessageCipher.open(sealed, key: key), text)
        }
        let sealed = try MessageCipher.seal("Hi", key: key)
        XCTAssertNotEqual(sealed, try MessageCipher.seal("Hi", key: key))
        XCTAssertNil(MessageCipher.open(sealed, key: SymmetricKey(size: .bits256)))
    }

    func testTypedTextIsNotEncryptedText() {
        for text in ["", "Hello", "yy1:", "yy1:hello", "yy1:aGk="] {
            XCTAssertFalse(MessageCipher.isSealed(text))
        }
    }

    func testLongestTextFitsTheServerLimits() throws {
        // The limits of isSealedText in firestore.rules.
        let longest = String(repeating: "\u{4E2D}", count: MessageEditing.maxLength)
        XCTAssertLessThanOrEqual(try MessageCipher.seal(longest, key: key).count, 22000)
        let family = MessageCipher.preview(String(repeating: "👨‍👩‍👧", count: 300))
        XCTAssertLessThanOrEqual(family.unicodeScalars.count, 280)
        XCTAssertTrue(family.hasSuffix("👨‍👩‍👧"))
        XCTAssertLessThanOrEqual(try MessageCipher.seal(family, key: key).count, 1600)
        XCTAssertEqual(MessageCipher.preview("Hi"), "Hi")
    }

    // MARK: - Keys

    /// Stands in for the server and the keychain.
    private final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var _saved: ChatKeyring?
        private var _response: ChatKeys.Response?
        private var _fetches = 0

        var saved: ChatKeyring? {
            get { lock.withLock { _saved } }
            set { lock.withLock { _saved = newValue } }
        }
        var response: ChatKeys.Response? {
            get { lock.withLock { _response } }
            set { lock.withLock { _response = newValue } }
        }
        var fetches: Int { lock.withLock { _fetches } }

        func fetch() throws -> ChatKeys.Response {
            try lock.withLock {
                _fetches += 1
                guard let _response else { throw URLError(.notConnectedToInternet) }
                return _response
            }
        }

        func keys(retryDelay: TimeInterval = 60) -> ChatKeys {
            ChatKeys(
                store: ChatKeyStore(load: { self.saved }, save: { self.saved = $0 }),
                retryDelay: retryDelay, currentUid: { "ann" }, fetch: { try self.fetch() }
            )
        }
    }

    private func response(encrypt: Bool = true, chats: [String] = ["chat-1"]) -> ChatKeys.Response {
        ChatKeys.Response(
            keys: Dictionary(uniqueKeysWithValues: chats.map { ($0, keyData.base64EncodedString()) }), encrypt: encrypt
        )
    }

    private func ring(encrypts: Bool = true) -> ChatKeyring {
        ChatKeyring(uid: "ann", keys: ["chat-1": keyData], encrypts: encrypts, fetchedAt: Date())
    }

    func testMissingKeyIsFetchedOnceAndObserversAreTold() async {
        let fake = Fake()
        fake.response = response()
        let keys = fake.keys()
        let told = expectation(description: "told")
        let stop = keys.observe { told.fulfill() }
        XCTAssertTrue(keys.isWaitingForKey(fromServer, chatId: "chat-1"))
        XCTAssertNil(keys.open(fromServer, chatId: "chat-1"))
        XCTAssertFalse(keys.isWaitingForKey("Hi", chatId: "chat-1"))
        await fulfillment(of: [told], timeout: 5)
        XCTAssertEqual(keys.open(fromServer, chatId: "chat-1"), "Dinner at 6? 🍕")
        XCTAssertEqual(fake.saved?.keys, ["chat-1": keyData])
        XCTAssertEqual(fake.fetches, 1)
        stop()
    }

    func testKeysWorkOfflineFromTheKeychain() throws {
        let fake = Fake()
        fake.saved = ring()
        let keys = fake.keys()
        XCTAssertEqual(keys.open(fromServer, chatId: "chat-1"), "Dinner at 6? 🍕")
        XCTAssertTrue(MessageCipher.isSealed(try keys.textToStore("Hi", chatId: "chat-1")))
        XCTAssertEqual(fake.fetches, 0)
    }

    func testTriesAgainAfterAFailure() async throws {
        let fake = Fake()
        let keys = fake.keys(retryDelay: 0.05)
        XCTAssertNil(keys.open(fromServer, chatId: "chat-1"))
        await keys.waitForKey("chat-1")
        fake.response = response()
        let told = expectation(description: "told")
        let stop = keys.observe { told.fulfill() }
        await fulfillment(of: [told], timeout: 5)
        XCTAssertNotNil(keys.open(fromServer, chatId: "chat-1"))
        stop()
    }

    func testNewChatWaitsForItsKeyBeforeSending() async throws {
        let fake = Fake()
        fake.saved = ring()
        fake.response = response(chats: ["chat-1", "new"])
        let keys = fake.keys()
        await keys.prepare(chatId: "new")
        XCTAssertTrue(MessageCipher.isSealed(try keys.textToStore("Hi", chatId: "new")))
        XCTAssertEqual(fake.fetches, 1)
        await keys.prepare(chatId: "new")
        XCTAssertEqual(fake.fetches, 1)
    }

    func testStaysPlainUntilTurnedOnOrWithoutAKey() async throws {
        let fake = Fake()
        fake.saved = ring(encrypts: false)
        let off = fake.keys()
        await off.prepare(chatId: "other")
        XCTAssertEqual(try off.textToStore("Hi", chatId: "chat-1"), "Hi")
        XCTAssertEqual(off.open(fromServer, chatId: "chat-1"), "Dinner at 6? 🍕")
        XCTAssertEqual(fake.fetches, 0)

        // Offline without the key: the server encrypts it later.
        fake.saved = ring()
        let offline = fake.keys()
        await offline.prepare(chatId: "other")
        XCTAssertEqual(try offline.textToStore("Hi", chatId: "other"), "Hi")
    }

    func testSignOutForgetsTheKeys() {
        let fake = Fake()
        fake.saved = ring()
        let keys = fake.keys()
        keys.forget()
        XCTAssertNil(fake.saved)
        XCTAssertNil(keys.open(fromServer, chatId: "chat-1"))
    }

    // MARK: - Messages

    func testMessagesPollsAndPreviewsAreReadable() throws {
        let fake = Fake()
        fake.saved = ring()
        let keys = fake.keys()
        let seal = { try MessageCipher.seal($0, key: self.key) }
        let message = FirestoreMapper.message(id: "m", chatId: "chat-1", data: [
            "senderId": "ann", "type": "text", "text": try seal("Poll: Where?"), "createdAt": Date(),
            "poll": ["question": try seal("Where?"), "options": [try seal("Home"), try seal("Out")]],
            "votes": ["ann": 1]
        ], keys: keys)
        XCTAssertEqual(message?.text, "Poll: Where?")
        XCTAssertEqual(message?.poll, Poll(question: "Where?", options: ["Home", "Out"]))
        XCTAssertEqual(message?.pollVotes, ["ann": 1])

        func chat(_ preview: String) -> Chat? {
            FirestoreMapper.chat(id: "chat-1", data: [
                "memberIds": ["ann", "bob"], "createdBy": "ann", "createdAt": Date(), "updatedAt": Date(),
                "lastMessageText": preview
            ], keys: keys)
        }
        XCTAssertEqual(chat(fromServer)?.lastMessageText, "Dinner at 6? 🍕")
        XCTAssertEqual(chat("Older")?.lastMessageText, "Older")
    }

    func testUnreadableTextIsNeverShownOrEdited() {
        let keys = Fake().keys()
        let message = FirestoreMapper.message(id: "m", chatId: "chat-1", data: [
            "senderId": "ann", "type": "text", "text": fromServer, "createdAt": Date()
        ], keys: keys)!
        XCTAssertNil(message.text)
        XCTAssertEqual(MessageHelpers.previewText(for: message), "New message")
        XCTAssertFalse(MessageEditing.canEdit(message, currentUid: "ann"))
        let chat = FirestoreMapper.chat(id: "chat-1", data: [
            "memberIds": ["ann", "bob"], "createdBy": "ann", "createdAt": Date(), "updatedAt": Date(),
            "lastMessageText": fromServer
        ], keys: keys)
        XCTAssertEqual(chat?.lastMessageText, "New message")
    }
}
