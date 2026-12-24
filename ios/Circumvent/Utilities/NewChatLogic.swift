import Foundation

/// Someone picked from Contacts: their name and phone numbers as saved, mobile numbers first.
struct ContactPick: Equatable, Sendable {
    let name: String
    let numbers: [String]
}

/// Someone who isn't on Yak Yak yet, shown in New Chat with an Invite button.
struct Invitee: Identifiable, Equatable, Hashable, Sendable {
    /// The contact's name. Nil when the number was typed in.
    let name: String?
    let e164: String

    var id: String { e164 }
    var label: String { name ?? PhoneNumberNormalizer.prettyE164(e164) }
}

/// The people chosen in New Chat: those who can be in the chat, and those who can only be invited.
struct NewChatPeople: Equatable, Sendable {
    /// The most members firestore.rules allows in a chat, counting the person who starts it.
    static let maxMembers = 16

    var recipients: [PhoneLookup] = []
    var invitees: [Invitee] = []

    mutating func add(_ lookup: PhoneLookup) {
        // They may have joined since they were first looked up.
        invitees.removeAll { $0.e164 == lookup.e164 }
        if !recipients.contains(where: { $0.uid == lookup.uid }) {
            recipients.append(lookup)
        }
    }

    mutating func add(_ invitee: Invitee) {
        if !invitees.contains(where: { $0.e164 == invitee.e164 }) {
            invitees.append(invitee)
        }
    }

    /// Looks up each picked contact by the phone numbers saved for them. The first number that is on
    /// Yak Yak wins; when none is, the contact's first usable number becomes an invite.
    /// Returns a message about anyone who couldn't be added or invited, or nil.
    mutating func add(
        picks: [ContactPick],
        ownPhone: String?,
        lookup: (String) async throws -> PhoneLookup?
    ) async -> String? {
        var unusable: [String] = []
        var unchecked: [String] = []
        for pick in picks {
            let numbers = Self.usableNumbers(pick.numbers)
            let others = numbers.filter { $0 != ownPhone }
            guard let first = others.first else {
                // A contact with only our own number is our own card: nothing to add or report.
                if numbers.isEmpty { unusable.append(pick.name) }
                continue
            }
            do {
                var found: PhoneLookup?
                for number in others {
                    found = try await lookup(number)
                    if found != nil { break }
                }
                if let found {
                    add(found)
                } else {
                    add(Invitee(name: pick.name, e164: first))
                }
            } catch {
                unchecked.append(pick.name)
            }
        }

        var messages: [String] = []
        if !unusable.isEmpty {
            messages.append("No usable phone number for \(unusable.formatted(.list(type: .and))). Type it in with the area code.")
        }
        if !unchecked.isEmpty {
            messages.append("Couldn't check \(unchecked.formatted(.list(type: .and))). Check your connection and try again.")
        }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    /// E.164 numbers in their saved order, without duplicates or numbers we can't read.
    static func usableNumbers(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { PhoneNumberNormalizer.normalize($0) }.filter { seen.insert($0).inserted }
    }
}

enum InviteMessage {
    /// The ready-made invitation. There is no store link to give until the app has an App Store id.
    static func text(appStoreID: String? = AppLinks.appStoreID) -> String {
        let invitation = "I'm on Yak Yak, a simple messaging app, and I'd like to chat with you there."
        guard let appStoreID else { return invitation + " Reply and I'll help you get it." }
        return invitation + " Get it here: https://apps.apple.com/app/id\(appStoreID)"
    }
}
