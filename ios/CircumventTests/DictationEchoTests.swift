import XCTest
@testable import Circumvent

final class DictationEchoTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)
    private let sent = "Can you pick up the kids at five and bring them home"

    private func echo(dictating: Bool = false) -> DictationEcho {
        var echo = DictationEcho()
        echo.messageSent(sent, wasDictating: dictating, now: now)
        return echo
    }

    func testClearsSecondHalfWrittenBackAfterSend() {
        var echo = echo()
        XCTAssertFalse(echo.shouldClear(draft: "", now: now))
        XCTAssertTrue(echo.shouldClear(draft: "at five and bring them home", now: now.addingTimeInterval(0.4)))
        // Punctuation, capitals and a revised word still count, and so does the full text.
        XCTAssertTrue(echo.shouldClear(draft: "At 5 and bring them home.", now: now.addingTimeInterval(1)))
        XCTAssertTrue(echo.shouldClear(draft: sent, now: now.addingTimeInterval(1.5)))
    }

    func testEachLateWriteExtendsTheWindow() {
        var echo = echo()
        XCTAssertTrue(echo.shouldClear(draft: "bring them home", now: now.addingTimeInterval(2.5)))
        XCTAssertTrue(echo.shouldClear(draft: "bring them home", now: now.addingTimeInterval(5)))
        XCTAssertFalse(echo.shouldClear(draft: "bring them home", now: now.addingTimeInterval(9)))
    }

    func testKeepsTypedAndSwipedText() {
        var echo = echo()
        // The same words as the sent text, one character or one word at a time.
        for draft in ["b", "br", "bring", "bring them", "bring them home"] {
            XCTAssertFalse(echo.shouldClear(draft: draft, now: now.addingTimeInterval(1)), draft)
        }
    }

    func testKeepsADifferentMessage() {
        var echo = echo(dictating: true)
        XCTAssertFalse(echo.shouldClear(draft: "Also grab some milk", now: now.addingTimeInterval(1)))
    }

    func testSingleWordOnlyClearedWhenDictating() {
        var typed = echo()
        XCTAssertFalse(typed.shouldClear(draft: "home", now: now.addingTimeInterval(1)))
        var dictated = echo(dictating: true)
        XCTAssertTrue(dictated.shouldClear(draft: "home", now: now.addingTimeInterval(1)))
        XCTAssertFalse(dictated.shouldClear(draft: "h", now: now.addingTimeInterval(1)))
    }

    func testNothingClearedBeforeASendOrAfterReset() {
        var fresh = DictationEcho()
        XCTAssertFalse(fresh.shouldClear(draft: sent, now: now))
        // A failed send puts the text back in the box; it must stay.
        var failed = echo(dictating: true)
        failed.reset()
        XCTAssertFalse(failed.shouldClear(draft: sent, now: now.addingTimeInterval(1)))
    }
}
