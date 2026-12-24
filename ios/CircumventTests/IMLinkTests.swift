import XCTest
@testable import Circumvent

final class IMLinkTests: XCTestCase {
    private let sam = PhoneLookup(e164: "+18015550101", uid: "sam", displayName: "Sam")

    private func link(_ string: String) throws -> IMLink {
        try XCTUnwrap(IMLink(url: XCTUnwrap(URL(string: string))), string)
    }

    private func destination(_ string: String) async throws -> IMLink.Destination {
        try await link(string).destination(ownPhone: "+18015550100", ownUid: "me") { number in
            number == self.sam.e164 ? self.sam : nil
        }
    }

    func testReadsPhoneNumbers() throws {
        for string in [
            "im:+18015550101", "im:8015550101", "im:18015550101", "im:801-555-0101", "im:+1.801.555.0101",
            "IM:+18015550101", "im://+18015550101", "im:%2B18015550101",
        ] {
            XCTAssertEqual(try link(string).phoneNumber, sam.e164, string)
        }
        XCTAssertEqual(try link("im:+442071838750").phoneNumber, "+442071838750")
    }

    func testOtherAddressesAreNotPhoneNumbers() throws {
        for string in [
            "im:", "im:sam@example.com", "im:8015550101@example.com", "im:911",
            "im:+18015550101,+18015550102", "im:+18015550101?body=Hi",
        ] {
            XCTAssertNil(try link(string).phoneNumber, string)
        }
    }

    func testRewritesTheLinkForMessages() throws {
        XCTAssertEqual(try link("im:+1-801-555-0101").messagesURL.absoluteString, "sms:+1-801-555-0101")
        XCTAssertEqual(try link("im:sam@example.com").messagesURL.absoluteString, "sms:sam@example.com")
        XCTAssertEqual(try link("im://+18015550101").messagesURL.absoluteString, "sms:+18015550101")
    }

    func testIgnoresOtherLinks() {
        for string in ["yakyak://join/AbC_123-xyzAbC_123-xyz", "sms:+18015550101", "https://example.com/im:1",
                       "app-1-380693005110-ios-366734c1038eb84bd0a997://firebaseauth/link"] {
            XCTAssertNil(IMLink(url: URL(string: string)!), string)
        }
        XCTAssertNil(JoinLink.code(from: URL(string: "im:+18015550101")!))
    }

    func testChoosesTheChatOrMessages() async throws {
        let person = try await destination("im:801-555-0101")
        XCTAssertEqual(person, .chat(sam))
        let stranger = try await destination("im:+18015550199")
        XCTAssertEqual(stranger, .messages)
        let email = try await destination("im:sam@example.com")
        XCTAssertEqual(email, .messages)
        let own = try await destination("im:8015550100")
        XCTAssertEqual(own, .ownNumber)
    }

    func testOwnAccountIsNotAChat() async throws {
        let own = try await link("im:+18015550101").destination(ownPhone: nil, ownUid: "sam") { _ in self.sam }
        XCTAssertEqual(own, .ownNumber)
    }

    func testFailedLookupGoesToMessages() async throws {
        let failed = try await link("im:+18015550101").destination(ownPhone: nil, ownUid: "me") { _ in
            throw URLError(.notConnectedToInternet)
        }
        XCTAssertEqual(failed, .messages)
    }

    func testAppOpensIMLinks() throws {
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        XCTAssertTrue(schemes.contains(IMLink.scheme))
        XCTAssertTrue(schemes.contains(JoinLink.scheme))
        XCTAssertTrue(schemes.contains { $0.hasPrefix("app-1-") })
    }
}
