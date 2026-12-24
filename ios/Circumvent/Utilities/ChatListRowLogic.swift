import Foundation

/// Whose name goes in front of the last message.
extension ChatListRowLogic {
    /// Name in front of a group's last message: "You", a first name, or the full name when
    /// two members share a first name. Nil when there's nothing to attribute: 1:1 chats, no
    /// messages, an unknown sender, or a deleted message (that preview already names the person).
    static func senderLabel(for chat: Chat, currentUid: String, profiles: [String: PublicProfile]) -> String? {
        guard chat.isGroup,
              let senderId = chat.lastMessageSenderId, !senderId.isEmpty,
              let text = chat.lastMessageText, !text.isEmpty,
              text != MessageDeletion.deletedLabel,
              !text.hasPrefix("\(MessageDeletion.deletedLabel) by ") else { return nil }
        if senderId == currentUid { return "You" }
        if let name = fullName(senderId, profiles), let first = firstName(name) {
            if name == AccountDeletion.deletedName { return name }
            let isShared = chat.memberIds.contains { uid in
                guard uid != senderId, uid != currentUid,
                      let other = fullName(uid, profiles).flatMap(firstName) else { return false }
                return other.caseInsensitiveCompare(first) == .orderedSame
            }
            return isShared ? name : first
        }
        return nil
    }

    /// VoiceOver description of the cluster, e.g. "Group with Brenda, Logan & 2 others".
    static func clusterDescription(
        for chat: Chat,
        currentUid: String,
        profiles: [String: PublicProfile]
    ) -> String {
        let cluster = cluster(for: chat, currentUid: currentUid, maxCircles: .max)
        let names = cluster.memberIds.map { fullName($0, profiles) }
        guard names.contains(where: { $0 != nil }) else { return ChatIdentity.genericGroupTitle }
        return "Group with " + ChatIdentity.defaultGroupTitle(memberNames: names)
    }

    private static func fullName(_ uid: String, _ profiles: [String: PublicProfile]) -> String? {
        guard let name = profiles[uid]?.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return name
    }

    private static func firstName(_ name: String) -> String? {
        name.split(whereSeparator: \.isWhitespace).first.map(String.init)
    }
}
