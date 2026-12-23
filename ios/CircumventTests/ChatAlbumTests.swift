import XCTest
@testable import Circumvent

final class ChatAlbumTests: XCTestCase {
    private func message(
        _ id: String,
        _ type: MessageType,
        at seconds: TimeInterval,
        path: String? = "chats/c1/media/alice/file",
        deleted: Bool = false
    ) -> Message {
        Message(
            id: id, chatId: "c1", senderId: "alice", type: type, mediaPath: path,
            createdAt: Date(timeIntervalSince1970: seconds), isDeleted: deleted
        )
    }

    func testPhotosAndVideosAreNewestFirst() {
        let items = ChatAlbum.items(from: [
            message("old", .image, at: 1),
            message("new", .image, at: 3),
            message("middle", .video, at: 2)
        ])
        XCTAssertEqual(items.map(\.id), ["new", "middle", "old"])
    }

    func testSameTimeKeepsAStableOrder() {
        let a = message("a", .image, at: 1)
        let b = message("b", .image, at: 1)
        XCTAssertEqual(ChatAlbum.items(from: [a, b]), ChatAlbum.items(from: [b, a]))
    }

    func testDeletedAndOtherMessagesAreLeftOut() {
        let items = ChatAlbum.items(from: [
            message("deleted photo", .image, at: 1, deleted: true),
            message("deleted video", .video, at: 2, path: nil, deleted: true),
            message("no file", .image, at: 3, path: nil),
            message("empty path", .video, at: 4, path: ""),
            message("voice", .audio, at: 5),
            message("text", .text, at: 6, path: nil),
            message("photo", .image, at: 7)
        ])
        XCTAssertEqual(items.map(\.id), ["photo"])
    }

    func testEmptyIsOnlyBelievedFromTheServer() {
        XCTAssertEqual(ChatAlbum(messages: [], isFromCache: true), .waitingForServer)
        XCTAssertEqual(ChatAlbum(messages: [], isFromCache: false), .loaded([]))
    }

    func testSavedPhotosShowWhileOffline() {
        let photo = message("p", .image, at: 1)
        XCTAssertEqual(ChatAlbum(messages: [photo], isFromCache: true), .loaded([photo]))
    }
}
