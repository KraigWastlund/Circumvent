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
            if let name = profiles[otherId]?.displayName, !name.isEmpty {
                return name
            }
            if let phone = chat.memberPhones[otherId] {
                return PhoneNumberNormalizer.prettyE164(phone)
            }
        }
        let names = chat.memberIds
            .filter { $0 != currentUid }
            .compactMap { profiles[$0]?.displayName }
            .filter { !$0.isEmpty }
        if !names.isEmpty {
            return names.joined(separator: ", ")
        }
        return chat.displayTitle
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
