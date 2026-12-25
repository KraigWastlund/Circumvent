import Foundation

enum ChatIdentity {
    static func dmKey(_ first: String, _ second: String) -> String {
        let ordered = [first, second].sorted()
        return "\(ordered[0])_\(ordered[1])"
    }

    static func sortedMemberIds(_ ids: [String]) -> [String] {
        Array(Set(ids)).sorted()
    }

    static func isDirectChat(memberIds: [String], title: String?) -> Bool {
        let unique = Set(memberIds)
        let named = !(title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return unique.count == 2 && !named
    }

    static func otherMemberId(in chat: Chat, currentUid: String) -> String? {
        chat.memberIds.first { $0 != currentUid }
    }

    static func displayTitle(
        for chat: Chat,
        currentUid: String,
        profiles: [String: PublicProfile]
    ) -> String {
        if let title = chat.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if !chat.isGroup, let otherId = otherMemberId(in: chat, currentUid: currentUid) {
            if let name = ChatDisplayName.name(for: otherId, in: chat, profile: profiles[otherId]) {
                return name
            }
        }
        // Untitled group (e.g. created before default titles were saved).
        let others = chat.memberIds.filter { $0 != currentUid }
        let names = others.map { ChatDisplayName.name(for: $0, in: chat, profile: profiles[$0]) }
        if names.contains(where: { !($0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }) {
            return defaultGroupTitle(memberNames: names)
        }
        return chat.displayTitle
    }

    /// Maximum chat title length enforced by Firestore rules.
    static let maxTitleLength = 80

    /// Title used when nobody's name is known.
    static let genericGroupTitle = "Group chat"

    /// Builds a readable default group title from member display names, e.g.
    /// "Kraig, Brenda", "Kraig, Brenda & Logan", or "Kraig, Brenda, Logan & 3 others".
    /// Missing or blank names are counted in "& N others" instead of shown.
    /// The result is never empty and never exceeds `maxLength`.
    static func defaultGroupTitle(
        memberNames: [String?],
        maxNamesShown: Int = 3,
        maxLength: Int = ChatIdentity.maxTitleLength
    ) -> String {
        let known = memberNames.compactMap { name -> String? in
            guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }
        let total = memberNames.count
        guard !known.isEmpty, maxLength > 0 else {
            return String(genericGroupTitle.prefix(max(maxLength, 1)))
        }

        var shownCount = min(known.count, max(maxNamesShown, 1))
        // Avoid "& 1 other" when that one person's name is known; just show it.
        if total - shownCount == 1, known.count > shownCount {
            shownCount += 1
        }

        while shownCount >= 1 {
            let title = format(names: Array(known.prefix(shownCount)), others: total - shownCount)
            if title.count <= maxLength {
                return title
            }
            shownCount -= 1
        }

        // Even a single name plus the "others" suffix is too long: shorten the name.
        let suffix = total > 1 ? " & \(total - 1) \(total - 1 == 1 ? "other" : "others")" : ""
        let room = maxLength - suffix.count - 1 // 1 for the ellipsis
        guard room >= 1 else {
            return String(known[0].prefix(maxLength))
        }
        return String(known[0].prefix(room)) + "…" + suffix
    }

    private static func format(names: [String], others: Int) -> String {
        if others > 0 {
            return names.joined(separator: ", ") + " & \(others) \(others == 1 ? "other" : "others")"
        }
        switch names.count {
        case 0:
            return genericGroupTitle
        case 1, 2:
            return names.joined(separator: ", ")
        default:
            return names.dropLast().joined(separator: ", ") + " & " + names[names.count - 1]
        }
    }

    /// The title to save for a group: the trimmed entered name (capped), or the
    /// default amalgamation of member names when the entry is blank.
    static func resolvedGroupTitle(
        entered: String?,
        memberNames: [String?],
        maxLength: Int = ChatIdentity.maxTitleLength
    ) -> String {
        if let trimmed = entered?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return String(trimmed.prefix(maxLength))
        }
        return defaultGroupTitle(memberNames: memberNames, maxLength: maxLength)
    }

    /// A group deleted from the user's list with exactly these people, so that starting it again
    /// brings it back with its messages. A name typed for the new group must be the same.
    static func hiddenGroup(
        in chats: [Chat], currentUid: String, recipientUids: [String], enteredTitle: String
    ) -> Chat? {
        let title = enteredTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let people = Set(recipientUids).union([currentUid])
        // One other person and no name is a 1:1 chat.
        guard people.count > 2 || !title.isEmpty else { return nil }
        return chats.first { chat in
            chat.isGroup && chat.isHidden(for: currentUid) && Set(chat.memberIds) == people
                && (title.isEmpty || !groupTitleChanged(entered: title, current: chat.title))
        }
    }

    /// Whether the Group name field differs from the saved title, ignoring outer spaces.
    /// Clearing a named group counts: it goes back to the default title.
    static func groupTitleChanged(entered: String, current: String?) -> Bool {
        entered.trimmingCharacters(in: .whitespacesAndNewlines)
            != (current ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the Group name field shows when the chat updates while it is open: the new title,
    /// unless the person has typed something else. Without this, someone else's rename would
    /// look like an edit here and be undone when the screen closes.
    static func groupTitleField(entered: String, previous: String?, updated: String?) -> String {
        groupTitleChanged(entered: entered, current: previous) ? entered : (updated ?? "")
    }

    /// Member display names in a stable order for default titles: the creator first,
    /// then everyone else in member order.
    static func memberNamesForDefaultTitle(
        in chat: Chat,
        profiles: [String: PublicProfile]
    ) -> [String?] {
        let ordered = chat.memberIds.contains(chat.createdBy)
            ? [chat.createdBy] + chat.memberIds.filter { $0 != chat.createdBy }
            : chat.memberIds
        return ordered.map { ChatDisplayName.name(for: $0, in: chat, profile: profiles[$0]) }
    }

    static func sortedChats(_ chats: [Chat]) -> [Chat] {
        chats.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id < rhs.id
        }
    }
}
