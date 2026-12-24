import Foundation

/// "Choose from Contacts" in Group info: invites picked contacts to a group that already exists.
/// Shows no phone numbers.
struct ContactInvites: Equatable, Sendable {
    static let nameless = "a contact without a name"

    /// Picked people who aren't on Yak Yak. They can be sent a message about it.
    var invitees: [Invitee] = []
    /// Those of `invitees` who were sent the message.
    var messaged: Set<Invitee.ID> = []
    /// Who was invited, and who didn't need it.
    var status: String?
    var error: String?

    /// Looks up `picks` and invites those who are on Yak Yak, one at a time so that one refusal
    /// doesn't stop the others. The server checks the same things again.
    /// - Parameter invitedIds: people with an open invite who aren't members yet.
    func inviting(
        picks: [ContactPick],
        ownPhone: String?,
        memberIds: [String],
        invitedIds: [String],
        lookup: (String) async throws -> PhoneLookup?,
        invite: (_ uid: String) async throws -> Void
    ) async -> ContactInvites {
        var people = NewChatPeople(invitees: invitees)
        let lookupError = await people.add(
            picks: picks.map(Self.withoutNumberAsName), ownPhone: ownPhone, lookup: lookup
        )
        var room = NewChatPeople.maxMembers - memberIds.count - invitedIds.count
        var invited: [String] = []
        var members: [String] = []
        var waiting: [String] = []
        var noRoom: [String] = []
        var problems: [String] = []
        for person in people.recipients {
            if memberIds.contains(person.uid) {
                members.append(person.displayName)
            } else if invitedIds.contains(person.uid) {
                waiting.append(person.displayName)
            } else if room <= 0 {
                noRoom.append(person.displayName)
            } else {
                do {
                    try await invite(person.uid)
                    room -= 1
                    invited.append(person.displayName)
                } catch let error as MemberDirectoryError where error.failure == .alreadyMember {
                    // Joined after the picker opened.
                    members.append(person.displayName)
                } catch {
                    problems.append("Couldn't invite \(person.displayName). \(error.localizedDescription)")
                }
            }
        }

        var statuses: [String] = []
        if !invited.isEmpty { statuses.append("Invited \(Self.joined(invited)).") }
        if !members.isEmpty {
            statuses.append("\(Self.joined(members)) \(members.count == 1 ? "is" : "are") already in this group.")
        }
        if !waiting.isEmpty {
            statuses.append("\(Self.joined(waiting)) \(waiting.count == 1 ? "is" : "are") already invited.")
        }
        if let ownPhone, !picks.isEmpty,
           picks.allSatisfy({ NewChatPeople.usableNumbers($0.numbers) == [ownPhone] }) {
            statuses.append("That's your own number.")
        }
        var errors = [lookupError].compactMap { $0 } + problems
        if !noRoom.isEmpty {
            errors.append("No room to invite \(Self.joined(noRoom)). A group can have up to \(NewChatPeople.maxMembers) people, counting open invites.")
        }
        return ContactInvites(
            invitees: people.invitees,
            messaged: messaged,
            status: statuses.isEmpty ? nil : statuses.joined(separator: "\n"),
            error: errors.isEmpty ? nil : errors.joined(separator: "\n")
        )
    }

    /// A contact saved without a name is named by their number, and Group info shows no numbers.
    private static func withoutNumberAsName(_ pick: ContactPick) -> ContactPick {
        guard pick.name.contains(where: \.isNumber), !pick.name.contains(where: \.isLetter) else { return pick }
        return ContactPick(name: nameless, numbers: pick.numbers)
    }

    private static func joined(_ names: [String]) -> String {
        names.formatted(.list(type: .and))
    }
}
