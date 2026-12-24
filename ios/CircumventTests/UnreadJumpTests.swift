import XCTest
@testable import Circumvent

final class UnreadJumpTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func message(_ second: Int, from sender: String = "ann", type: MessageType = .text) -> Message {
        Message(id: "m\(second)", chatId: "c", senderId: sender, type: type, text: "hi", createdAt: at(Double(second)))
    }

    /// Came back at 100 s, having read up to `readAt`.
    private func jump(
        readAt: Double?, _ messages: [Message], hasOlder: Bool = false
    ) -> UnreadJump {
        var jump = UnreadJump()
        jump.cameBack(readAt: readAt.map { at($0) }, now: at(100))
        jump.messagesChanged(messages, hasOlder: hasOlder, currentUid: "me")
        return jump
    }

    /// Rows of 100 points, the first one at `top`.
    private func frames(_ ids: [String], top: CGFloat) -> [String: CGRect] {
        Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
            (id, CGRect(x: 0, y: top + CGFloat(index) * 100, width: 300, height: 100))
        })
    }

    func testFindsLastReadAndFirstUnread() {
        let jump = jump(readAt: 2.5, (1...6).map { message($0) })
        XCTAssertEqual(jump.spot, .init(lastReadId: "m2", firstUnreadId: "m3", newestUnreadId: "m6", isLoaded: true))
        XCTAssertEqual(jump.dividerId, "m3")
        XCTAssertTrue(jump.isWaiting)
    }

    func testNothingUnreadOrNeverRead() {
        XCTAssertNil(jump(readAt: 9, (1...6).map { message($0) }).spot)
        XCTAssertNil(jump(readAt: nil, (1...6).map { message($0) }).spot)
        XCTAssertFalse(jump(readAt: 9, []).isWaiting)
    }

    func testMessagesThatArriveWhileThereDoNotCount() {
        XCTAssertNil(jump(readAt: 50, [message(10), message(101), message(102)]).spot)
        XCTAssertEqual(jump(readAt: 50, [message(10), message(60), message(101)]).spot?.newestUnreadId, "m60")
    }

    func testOwnMessageMeansEverythingAboveWasRead() {
        XCTAssertEqual(jump(readAt: 1, [message(1), message(2), message(3, from: "me"), message(4)]).dividerId, "m4")
        XCTAssertNil(jump(readAt: 1, [message(1), message(2), message(3, from: "me")]).spot)
        // Sent after coming back: the spot stays.
        XCTAssertEqual(jump(readAt: 1, [message(1), message(2), message(101, from: "me")]).dividerId, "m2")
    }

    func testSystemMessagesAreNotUnread() {
        let added = message(2, from: "system", type: .memberAdded)
        XCTAssertNil(jump(readAt: 1, [message(1), added]).spot)
        let spot = jump(readAt: 1, [message(1), added, message(3)]).spot
        XCTAssertEqual(spot?.lastReadId, "m2")
        XCTAssertEqual(spot?.firstUnreadId, "m3")
    }

    func testLastReadMessageNotLoadedYet() {
        var jump = jump(readAt: 2, (10...20).map { message($0) }, hasOlder: true)
        XCTAssertEqual(jump.spot?.isLoaded, false)
        XCTAssertNil(jump.dividerId)
        let ids = (10...20).map { "m\($0)" }
        XCTAssertEqual(jump.position(orderedIds: ids, rowFrames: frames(ids, top: 0), viewportHeight: 500), .above)

        jump.messagesChanged((1...20).map { message($0) }, hasOlder: true, currentUid: "me")
        XCTAssertEqual(jump.dividerId, "m3")
        XCTAssertEqual(jump.spot?.lastReadId, "m2")
    }

    func testWholeChatUnread() {
        let spot = jump(readAt: 0, [message(1), message(2)]).spot
        XCTAssertEqual(spot, .init(lastReadId: nil, firstUnreadId: "m1", newestUnreadId: "m2", isLoaded: true))
    }

    func testVisitedUntilMoreMissedMessagesLoad() {
        var jump = jump(readAt: 2, (1...4).map { message($0) })
        jump.visited()
        XCTAssertFalse(jump.isWaiting)
        XCTAssertEqual(jump.dividerId, "m3")
        // One that arrives now changes nothing.
        jump.messagesChanged((1...4).map { message($0) } + [message(101)], hasOlder: false, currentUid: "me")
        XCTAssertFalse(jump.isWaiting)
        // The server had more than the local copy.
        jump.messagesChanged((1...30).map { message($0) }, hasOlder: false, currentUid: "me")
        XCTAssertTrue(jump.isWaiting)
    }

    func testComingBackAgain() {
        var jump = jump(readAt: 2, (1...4).map { message($0) })
        // Not visited yet: the old spot stays, though everything is marked read by now.
        jump.cameBack(readAt: at(100), now: at(200))
        jump.messagesChanged((1...4).map { message($0) } + [message(150)], hasOlder: false, currentUid: "me")
        XCTAssertEqual(jump.dividerId, "m3")
        XCTAssertTrue(jump.isWaiting)

        jump.visited()
        jump.cameBack(readAt: at(160), now: at(300))
        jump.messagesChanged((1...4).map { message($0) } + [message(150)], hasOlder: false, currentUid: "me")
        XCTAssertEqual(jump.dividerId, "m3")
        XCTAssertFalse(jump.isWaiting)
        jump.messagesChanged([message(150), message(250)], hasOlder: false, currentUid: "me")
        XCTAssertEqual(jump.dividerId, "m250")
        XCTAssertTrue(jump.isWaiting)
    }

    /// Opened from a notification: the app became active again after the chat was marked read,
    /// but before the missed messages had loaded.
    func testComingBackTwiceBeforeMissedMessagesLoad() {
        var jump = UnreadJump()
        jump.cameBack(readAt: at(10), now: at(100))
        let local = (1...10).map { message($0) }
        jump.messagesChanged(local, hasOlder: false, currentUid: "me", isConfirmed: false)
        XCTAssertFalse(jump.isWaiting)

        jump.cameBack(readAt: at(100), now: at(101))
        jump.messagesChanged(local + (11...30).map { message($0) }, hasOlder: false, currentUid: "me")
        XCTAssertEqual(jump.dividerId, "m11")
        XCTAssertTrue(jump.isWaiting)
    }

    /// The server has nothing to add to what was seen, so it never confirms anything.
    func testSeenMessagesStayReadWithoutConfirmation() {
        var jump = UnreadJump()
        jump.cameBack(readAt: at(2), now: at(100))
        let loaded = (1...4).map { message($0) }
        jump.messagesChanged(loaded, hasOlder: false, currentUid: "me", isConfirmed: false)
        XCTAssertEqual(jump.dividerId, "m3")
        jump.visited()

        jump.cameBack(readAt: at(100), now: at(300))
        jump.messagesChanged(loaded + [message(200)], hasOlder: false, currentUid: "me")
        XCTAssertEqual(jump.dividerId, "m200")
        XCTAssertTrue(jump.isWaiting)
    }

    func testComingBackAfterNothingWasMissed() {
        var jump = jump(readAt: 10, (1...10).map { message($0) })
        XCTAssertFalse(jump.isWaiting)
        // Arrived and was read in the thread.
        jump.messagesChanged((1...10).map { message($0) } + [message(150)], hasOlder: false, currentUid: "me")
        jump.cameBack(readAt: at(150), now: at(200))
        jump.messagesChanged((1...10).map { message($0) } + [message(150)], hasOlder: false, currentUid: "me")
        XCTAssertNil(jump.spot)
    }

    func testUnfinishedUntilTheSpotIsPlaced() {
        var jump = UnreadJump()
        XCTAssertNil(jump.unfinishedReadAt)
        jump.cameBack(readAt: at(2), now: at(100))
        jump.messagesChanged([message(1), message(2)], hasOlder: false, currentUid: "me", isConfirmed: false)
        XCTAssertEqual(jump.unfinishedReadAt, at(2))
        let all = (1...20).map { message($0) }
        jump.messagesChanged(all, hasOlder: false, currentUid: "me")
        XCTAssertEqual(jump.unfinishedReadAt, at(2))
        jump.placed()
        XCTAssertNil(jump.unfinishedReadAt)
        jump.messagesChanged(all + [message(101)], hasOlder: false, currentUid: "me")
        XCTAssertNil(jump.unfinishedReadAt)

        XCTAssertNil(self.jump(readAt: 50, all).unfinishedReadAt)
    }

    /// Kraig's test: 20 missed messages, and the list has gone to the bottom.
    func testTwentyMissedMessagesAreAbove() {
        let messages = (1...30).map { message($0) }
        let ids = messages.map(\.id)
        let jump = jump(readAt: 10, messages)
        var laidOut = frames(Array(ids[22...]), top: -300)
        XCTAssertEqual(jump.position(orderedIds: ids, rowFrames: laidOut, viewportHeight: 500), .above)

        // Left behind from before the missed messages were added.
        laidOut.merge(frames(Array(ids[5..<10]), top: 0)) { $1 }
        XCTAssertEqual(jump.position(orderedIds: ids, rowFrames: laidOut, viewportHeight: 500), .onScreen)
        let real = ChatAutoScroll.framesUpFromBottom(orderedIds: ids, rowFrames: laidOut)
        XCTAssertEqual(Set(real.keys), Set(ids[22...]))
        XCTAssertEqual(jump.position(orderedIds: ids, rowFrames: real, viewportHeight: 500), .above)
    }

    func testFramesUpFromBottomStopsAtOverlap() {
        let ids = (1...6).map { "m\($0)" }
        var laidOut = frames(Array(ids[3...]), top: 100)
        laidOut["m3"] = CGRect(x: 0, y: 150, width: 300, height: 100)
        XCTAssertEqual(
            Set(ChatAutoScroll.framesUpFromBottom(orderedIds: ids, rowFrames: laidOut).keys), ["m4", "m5", "m6"]
        )
        laidOut["m6"] = nil
        XCTAssertTrue(ChatAutoScroll.framesUpFromBottom(orderedIds: ids, rowFrames: laidOut).isEmpty)
    }

    /// A stalled layout, or a list still on its way, must not be taken for a list at rest.
    @MainActor
    func testWaitsUntilTheListIsReady() async {
        let tracker = ChatAutoScrollTracker()
        var isReady = false
        var result: Bool?
        tracker.whenSettled(isReady: { isReady }) { result = $0 }
        try? await Task.sleep(for: .milliseconds(800))
        XCTAssertNil(result)
        isReady = true
        for _ in 0..<50 where result == nil { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(result, true)
    }

    func testPosition() {
        let ids = (1...20).map { "m\($0)" }
        let jump = jump(readAt: 5, (1...20).map { message($0) })
        func position(firstRow: Int, top: CGFloat = 0) -> UnreadJump.Position {
            let laidOut = Array(ids[(firstRow - 1)..<min(firstRow + 5, ids.count)])
            return jump.position(orderedIds: ids, rowFrames: frames(laidOut, top: top), viewportHeight: 500)
        }
        XCTAssertEqual(position(firstRow: 12), .above)
        XCTAssertEqual(position(firstRow: 6, top: -50), .above)
        XCTAssertEqual(position(firstRow: 5, top: -50), .onScreen)
        XCTAssertEqual(position(firstRow: 6), .onScreen)
        XCTAssertEqual(position(firstRow: 1), .onScreen)
        XCTAssertEqual(jump.position(orderedIds: ids, rowFrames: [:], viewportHeight: 500), .unknown)

        let late = self.jump(readAt: 15, (1...20).map { message($0) })
        XCTAssertEqual(late.position(orderedIds: ids, rowFrames: frames(Array(ids[0..<5]), top: 0), viewportHeight: 500), .below)
    }
}
