import XCTest
@testable import Circumvent

final class ReleaseNotesTests: XCTestCase {
    /// Fails when the build number is bumped without adding that build to ReleaseNotes.json.
    func testCurrentBuildIsTheNewestEntry() {
        XCTAssertEqual(ReleaseNotes.all.first.map { String($0.build) }, AppVersion.build)
    }

    /// Builds 1 to 15 shipped as 0.1.0 and keep that version. Later builds must match the app's version when added.
    func testVersions() throws {
        for note in ReleaseNotes.all where note.build <= 15 {
            XCTAssertEqual(note.version, "0.1.0", "build \(note.build)")
        }
        let newest = try XCTUnwrap(ReleaseNotes.all.first)
        if newest.build > 15 {
            XCTAssertEqual(newest.version, AppVersion.version)
        }
    }

    /// What's New is for users. Tester steps belong only in TestFlight's "What to Test".
    func testNotesHaveNoTesterWording() {
        for note in ReleaseNotes.all {
            for pattern in [#"\bto test\b"#, #"\bbuilds?\b"#, #"\btestflight\b"#, #"\btesters?\b"#, #"\bolder versions?\b"#] {
                XCTAssertNil(note.notes.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                             "build \(note.build) matches \(pattern)")
            }
        }
    }

    func testLogCoversEveryBuildNewestFirst() {
        let builds = ReleaseNotes.all.map(\.build)
        XCTAssertFalse(builds.isEmpty)
        XCTAssertEqual(builds, Array((1...max(builds.count, 1)).reversed()))
    }

    func testEveryEntryHasNotesAndAValidDate() {
        for note in ReleaseNotes.all {
            XCTAssertFalse(note.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "build \(note.build)")
            XCTAssertNotNil(note.day, "build \(note.build)")
        }
    }

    func testDayIsTheSameCalendarDayLocally() throws {
        let note = ReleaseNote(build: 1, version: "0.1.0", date: "2026-12-22", notes: "Hi")
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: try XCTUnwrap(note.day))
        XCTAssertEqual([parts.year, parts.month, parts.day], [2026, 12, 22])
    }

    func testDecodeSortsNewestFirstAndKeepsLineBreaks() throws {
        let json = #"[{"build":9,"version":"0.1.0","date":"2026-12-22","notes":"A.\nB."},{"build":10,"version":"0.1.0","date":"2026-12-23","notes":"C."}]"#
        let notes = try ReleaseNotes.decode(Data(json.utf8))
        XCTAssertEqual(notes.map(\.build), [10, 9])
        XCTAssertEqual(notes.last?.notes, "A.\nB.")
    }
}
