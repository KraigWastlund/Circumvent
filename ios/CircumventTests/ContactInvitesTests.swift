import XCTest
@testable import Circumvent

@MainActor
final class ContactInvitesTests: XCTestCase {
    private let own = "+18015550100"
    private let directory = [
        PhoneLookup(e164: "+18015550101", uid: "sam", displayName: "Sam"),
        PhoneLookup(e164: "+18015550102", uid: "alex", displayName: "Alex"),
        PhoneLookup(e164: "+18015550103", uid: "bob", displayName: "Bob")
    ]
    private let samPick = ContactPick(name: "Sam S", numbers: ["(801) 555-0101"])
    private let alexPick = ContactPick(name: "Alex A", numbers: ["(801) 555-0102"])
    private let bobPick = ContactPick(name: "Bob B", numbers: ["(801) 555-0103"])
    private let patPick = ContactPick(name: "Pat P", numbers: ["(801) 555-0199"])
    private var asked: [String] = []

    private func pick(
        _ picks: [ContactPick],
        from before: ContactInvites = ContactInvites(),
        members: [String] = ["me"],
        invited: [String] = [],
        failures: [String: MemberDirectoryFailure] = [:]
    ) async -> ContactInvites {
        await before.inviting(
            picks: picks, ownPhone: own, memberIds: members, invitedIds: invited,
            lookup: { number in self.directory.first { $0.e164 == number } },
            invite: { uid in
                if let failure = failures[uid] { throw MemberDirectoryError(failure: failure) }
                self.asked.append(uid)
            }
        )
    }

    func testSomeoneOnYakYakIsInvitedAndSomeoneElseCanBeSentAMessage() async {
        let result = await pick([samPick, patPick])
        XCTAssertEqual(asked, ["sam"])
        XCTAssertEqual(result, ContactInvites(
            invitees: [Invitee(name: "Pat P", e164: "+18015550199")], status: "Invited Sam."
        ))
    }

    func testMembersAndInvitedPeopleAreNotInvitedAgain() async {
        let result = await pick([samPick, alexPick, bobPick], members: ["me", "sam", "bob"], invited: ["alex"])
        XCTAssertEqual(asked, [])
        XCTAssertEqual(result.status, "Sam and Bob are already in this group.\nAlex is already invited.")
        XCTAssertNil(result.error)
    }

    func testOpenInvitesCountTowardTheLimit() async {
        let result = await pick([samPick, alexPick], members: (0..<13).map { "member\($0)" }, invited: ["cara", "dan"])
        XCTAssertEqual(asked, ["sam"])
        XCTAssertEqual(result.status, "Invited Sam.")
        XCTAssertEqual(result.error, "No room to invite Alex. A group can have up to 16 people, counting open invites.")
    }

    func testOneRefusalDoesNotStopTheOthers() async {
        let result = await pick(
            [samPick, alexPick, bobPick], failures: ["sam": .other("Try again."), "bob": .alreadyMember]
        )
        XCTAssertEqual(asked, ["alex"])
        XCTAssertEqual(result.status, "Invited Alex.\nBob is already in this group.")
        XCTAssertEqual(result.error, "Couldn't invite Sam. Try again.")
    }

    func testAContactWithoutANameDoesNotShowTheirNumber() async {
        let result = await pick([
            ContactPick(name: "(801) 555-0199", numbers: ["8015550199"]),
            ContactPick(name: "555-0101", numbers: ["555-0101"])
        ])
        XCTAssertEqual(result.invitees, [Invitee(name: ContactInvites.nameless, e164: "+18015550199")])
        XCTAssertEqual(
            result.error,
            "No usable phone number for a contact without a name. Type it in with the area code."
        )
    }

    func testYourOwnCardIsExplained() async {
        let result = await pick([ContactPick(name: "Me", numbers: [own])])
        XCTAssertEqual(result, ContactInvites(status: "That's your own number."))
    }

    func testEarlierPeopleStayUntilTheyJoin() async {
        let pat = Invitee(name: "Pat P", e164: "+18015550199")
        let before = ContactInvites(
            invitees: [pat, Invitee(name: "Sam S", e164: "+18015550101")],
            messaged: [pat.id], status: "Old", error: "Old"
        )
        let after = await pick([samPick], from: before)
        XCTAssertEqual(asked, ["sam"])
        XCTAssertEqual(after, ContactInvites(invitees: [pat], messaged: [pat.id], status: "Invited Sam."))
    }
}
