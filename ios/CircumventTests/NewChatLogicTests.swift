import Contacts
import XCTest
@testable import Circumvent

final class NewChatLogicTests: XCTestCase {
    private struct Offline: Error {}

    private let sam = PhoneLookup(e164: "+18015550101", uid: "sam", displayName: "Sam")
    private let alex = PhoneLookup(e164: "+18015550102", uid: "alex", displayName: "Alex")

    private func directory(_ e164: String) -> PhoneLookup? {
        [sam, alex].first { $0.e164 == e164 }
    }

    func testSeveralContactsAreAddedAtOnceAndOthersBecomeInvites() async {
        var people = NewChatPeople()
        let message = await people.add(picks: [
            ContactPick(name: "Sam S", numbers: ["(801) 555-0101"]),
            ContactPick(name: "Pat P", numbers: ["801-555-0199", "801-555-0198"]),
            ContactPick(name: "Alex A", numbers: ["+1 801 555 0102"])
        ], ownPhone: "+18015550100") { self.directory($0) }

        XCTAssertNil(message)
        XCTAssertEqual(people.recipients, [sam, alex])
        XCTAssertEqual(people.invitees, [Invitee(name: "Pat P", e164: "+18015550199")])
    }

    func testAnyOfAContactsNumbersCanMatch() async {
        var people = NewChatPeople()
        let message = await people.add(
            picks: [ContactPick(name: "Sam S", numbers: ["8015550177", "8015550101"])],
            ownPhone: nil
        ) { self.directory($0) }
        XCTAssertNil(message)
        XCTAssertEqual(people.recipients, [sam])
        XCTAssertTrue(people.invitees.isEmpty)
    }

    func testOwnNumberIsNeverLookedUpAndUnusableNumbersAreReported() async {
        var people = NewChatPeople()
        let message = await people.add(picks: [
            ContactPick(name: "Me", numbers: ["8015550101"]),
            ContactPick(name: "Shorty", numbers: ["555-0101"])
        ], ownPhone: "+18015550101") { self.directory($0) }
        XCTAssertEqual(people, NewChatPeople())
        XCTAssertEqual(message, "No usable phone number for Shorty. Type it in with the area code.")
    }

    func testAFailedLookupIsNotAnInviteAndKeepsTheOthers() async {
        var people = NewChatPeople()
        let message = await people.add(picks: [
            ContactPick(name: "Pat P", numbers: ["8015550199"]),
            ContactPick(name: "Sam S", numbers: ["8015550101"])
        ], ownPhone: nil) { number in
            if number == "+18015550199" { throw Offline() }
            return self.directory(number)
        }
        XCTAssertEqual(people.recipients, [sam])
        XCTAssertTrue(people.invitees.isEmpty)
        XCTAssertEqual(message, "Couldn't check Pat P. Check your connection and try again.")
    }

    func testAddingAgainDoesNotDuplicateAndJoiningClearsTheInvite() {
        var people = NewChatPeople()
        people.add(Invitee(name: nil, e164: sam.e164))
        people.add(Invitee(name: "Sam S", e164: sam.e164))
        XCTAssertEqual(people.invitees.count, 1)
        XCTAssertEqual(people.invitees[0].label, "(801) 555-0101")
        people.add(sam)
        people.add(sam)
        XCTAssertEqual(people, NewChatPeople(recipients: [sam], invitees: []))
    }

    func testInviteTextOnlyHasAStoreLinkOnceThereIsOne() {
        XCTAssertFalse(InviteMessage.text(appStoreID: nil).contains("http"))
        XCTAssertTrue(InviteMessage.text(appStoreID: "123").hasSuffix("https://apps.apple.com/app/id123"))
    }

    func testContactNumbersPutMobileFirst() {
        let contact = CNMutableContact()
        contact.givenName = "Sam"
        contact.familyName = "Smith"
        contact.phoneNumbers = [
            CNLabeledValue(label: CNLabelHome, value: CNPhoneNumber(stringValue: "8015550111")),
            CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: "8015550101"))
        ]
        XCTAssertEqual(ContactPick(contact: contact), ContactPick(name: "Sam Smith", numbers: ["8015550101", "8015550111"]))
    }
}
