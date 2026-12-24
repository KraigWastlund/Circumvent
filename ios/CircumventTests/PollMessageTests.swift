import XCTest
@testable import Circumvent

final class PollMessageTests: XCTestCase {
    private let poll = Poll(question: "Pizza or tacos?", options: ["Pizza", "Tacos"])

    private func data(poll: Any?, votes: Any? = nil) -> [String: Any] {
        var data: [String: Any] = [
            "senderId": "a", "type": "text", "text": "Poll: Pizza or tacos?\n• Pizza\n• Tacos", "createdAt": Date()
        ]
        data["poll"] = poll
        data["votes"] = votes
        return data
    }

    private func message(poll: Any?, votes: Any? = nil) -> Message {
        FirestoreMapper.message(id: "m", chatId: "c", data: data(poll: poll, votes: votes))!
    }

    func testMapsPollAndVotes() {
        let mapped = message(poll: PollMessage.fields(for: poll), votes: ["a": 1, "b": 0, "c": 2, "d": -1, "e": "0"])
        XCTAssertEqual(mapped.poll, poll)
        XCTAssertTrue(mapped.isPoll)
        XCTAssertEqual(mapped.pollVotes, ["a": 1, "b": 0])
        XCTAssertEqual(MessageHelpers.previewText(for: mapped), "Poll: Pizza or tacos?")
    }

    func testOlderAppsGetReadableText() {
        XCTAssertEqual(PollMessage.fallbackText(for: poll), "Poll: Pizza or tacos?\n• Pizza\n• Tacos")
    }

    func testBadPollFallsBackToText() {
        let bad: [Any] = [
            "Pizza?",
            ["question": "", "options": ["A", "B"]],
            ["question": "Q", "options": ["A"]],
            ["question": "Q", "options": ["A", 2] as [Any]],
            ["question": "Q", "options": (0...10).map(String.init)] as [String: Any],
            ["options": ["A", "B"]]
        ]
        for value in bad {
            let mapped = message(poll: value, votes: ["a": 0])
            XCTAssertFalse(mapped.isPoll, "\(value)")
            XCTAssertEqual(mapped.pollVotes, [:])
            XCTAssertEqual(MessageHelpers.copyableText(for: mapped), PollMessage.fallbackText(for: poll))
        }
    }

    func testPollCanBeDeletedRepliedAndReactedToButNotEdited() {
        let mapped = message(poll: PollMessage.fields(for: poll))
        XCTAssertFalse(MessageEditing.canEdit(mapped, currentUid: "a"))
        XCTAssertTrue(MessageDeletion.canDelete(mapped, currentUid: "a"))
        XCTAssertTrue(MessageDeletion.canReact(to: mapped))
        XCTAssertTrue(MessageDeletion.clearedFields.contains(PollMessage.field))
        XCTAssertTrue(MessageDeletion.clearedFields.contains(PollMessage.votesField))
        XCTAssertEqual(
            MessageReply.quote(of: mapped, senderName: "Kraig", senderColorHex: nil).text, "Poll: Pizza or tacos?"
        )
    }

    func testDeletedPollShowsNothing() {
        var fields = data(poll: PollMessage.fields(for: poll), votes: ["a": 0])
        fields["deleted"] = true
        let mapped = FirestoreMapper.message(id: "m", chatId: "c", data: fields)!
        XCTAssertFalse(mapped.isPoll)
        XCTAssertNil(PollMessage.results(for: mapped, currentUid: "a"))
        XCTAssertEqual(mapped.pollVotes, [:])
    }

    func testResults() throws {
        let mapped = message(poll: PollMessage.fields(for: poll), votes: ["c": 0, "b": 0, "a": 0, "d": 1])
        let results = try XCTUnwrap(PollMessage.results(for: mapped, currentUid: "d"))
        XCTAssertEqual(results.options.map(\.voterIds), [["a", "b", "c"], ["d"]])
        XCTAssertEqual(results.options.map(\.share), [0.75, 0.25])
        XCTAssertEqual(results.options.map(\.isMine), [false, true])
        XCTAssertEqual(results.options.map(\.countText), ["3 votes", "1 vote"])
        XCTAssertEqual(results.totalText, "4 votes")

        let empty = try XCTUnwrap(PollMessage.results(
            for: message(poll: PollMessage.fields(for: poll)), currentUid: "d"
        ))
        XCTAssertEqual(empty.options.map(\.share), [0, 0])
        XCTAssertEqual(empty.totalText, "No votes yet")
    }

    func testTappingVotesChangesAndTakesBack() {
        XCTAssertEqual(PollMessage.vote(afterTapping: 1, current: nil), 1)
        XCTAssertEqual(PollMessage.vote(afterTapping: 1, current: 0), 1)
        XCTAssertNil(PollMessage.vote(afterTapping: 1, current: 1))
    }

    private func draft(_ question: String, _ options: [String]) -> PollDraft {
        PollDraft(Poll(question: question, options: options))
    }

    func testDraftCleansUpWhatWasEntered() {
        XCTAssertEqual(
            draft(" Pizza or\ntacos? ", ["  Pizza ", "", "Tacos\n"]).poll,
            Poll(question: "Pizza or tacos?", options: ["Pizza", "Tacos"])
        )
        XCTAssertEqual(PollDraft(poll).poll, poll)
    }

    func testDraftIsNotReadyUntilComplete() {
        XCTAssertTrue(PollDraft().isBlank)
        XCTAssertNil(PollDraft().poll)
        for incomplete in [draft("", ["A", "B"]), draft("Q", ["A", " "])] {
            XCTAssertNil(incomplete.poll)
            XCTAssertNil(incomplete.problem)
            XCTAssertFalse(incomplete.isBlank)
        }
    }

    func testDraftLimits() {
        XCTAssertNotNil(draft(String(repeating: "q", count: 300), ["A", String(repeating: "b", count: 100)]).poll)
        for bad in [
            draft(String(repeating: "q", count: 301), ["A", "B"]),
            draft("Q", ["A", String(repeating: "b", count: 101)]),
            draft("Q", ["Pizza", "pizza "])
        ] {
            XCTAssertNotNil(bad.problem)
            XCTAssertNil(bad.poll)
        }
        XCTAssertTrue(PollDraft().canAddOption)
        XCTAssertFalse(PollDraft().canRemoveOption)
        let full = draft("Q", (1...10).map { "Choice \($0)" })
        XCTAssertNotNil(full.poll)
        XCTAssertFalse(full.canAddOption)
        XCTAssertTrue(full.canRemoveOption)
    }
}
