import Foundation

/// An `im:NUMBER` or `im:EMAIL` link, which iOS opens in the default messaging app (Settings >
/// Apps > Default Apps > Messaging). Numbers of people on Yak Yak open a chat; Apple asks apps
/// to hand everything else to Messages as an `sms:` link.
struct IMLink: Equatable {
    static let scheme = "im"

    enum Destination: Equatable {
        case chat(PhoneLookup)
        /// The person's own number: just open the app.
        case ownNumber
        case messages
    }

    /// The number in E.164, or nil for an email or anything else that isn't a phone number.
    let phoneNumber: String?
    /// The same link for Messages.
    let messagesURL: URL

    /// nil when this isn't an `im:` link.
    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let address = url.absoluteString.dropFirst(Self.scheme.count + 1).drop { $0 == "/" }
        guard let messagesURL = URL(string: "sms:\(address)") else { return nil }
        self.messagesURL = messagesURL
        let decoded = String(address).removingPercentEncoding ?? ""
        phoneNumber = decoded.wholeMatch(of: /[0-9+.\-]+/) == nil ? nil : PhoneNumberNormalizer.normalize(decoded)
    }

    /// A failed lookup also goes to Messages, so the person can always write their message.
    func destination(
        ownPhone: String?, ownUid: String, lookup: (String) async throws -> PhoneLookup?
    ) async -> Destination {
        guard let phoneNumber else { return .messages }
        if phoneNumber == ownPhone { return .ownNumber }
        guard let person = try? await lookup(phoneNumber) else { return .messages }
        return person.uid == ownUid ? .ownNumber : .chat(person)
    }
}

/// An `im:` link the person opened. Each opening counts, also of the same link.
struct OpenedIMLink: Identifiable {
    let id = UUID()
    var link: IMLink
}
