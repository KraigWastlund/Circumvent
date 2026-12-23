import Foundation

/// What a chat list row shows about the people in a group: whose avatars go in the
/// cluster and whose name goes in front of the last message.
enum ChatListRowLogic {
    static let maxClusterCircles = 4

    struct Cluster: Equatable {
        /// Members who get their own circle, in a stable order.
        var memberIds: [String]
        /// Members left out, shown as a "+N" circle. 0 when everyone fits.
        var overflow: Int
    }

    /// The other members, creator first and then in member order, so a group's cluster
    /// doesn't rearrange as messages come in. Someone alone in a group sees themselves.
    static func cluster(for chat: Chat, currentUid: String, maxCircles: Int = maxClusterCircles) -> Cluster {
        var seen = Set<String>()
        let ordered = (chat.memberIds.filter { $0 == chat.createdBy } + chat.memberIds)
            .filter { seen.insert($0).inserted }
        let others = ordered.filter { $0 != currentUid }
        let people = others.isEmpty ? ordered : others
        guard people.count > maxCircles else { return Cluster(memberIds: people, overflow: 0) }
        let shown = max(maxCircles - 1, 0)
        return Cluster(memberIds: Array(people.prefix(shown)), overflow: people.count - shown)
    }

    /// Name in front of a group's last message: "You", a first name, the full name when
    /// two members share a first name, or a phone number. Nil when there's nothing to
    /// attribute: 1:1 chats, no messages, an unknown sender, or a deleted message (that
    /// preview already names the person).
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
        return chat.memberPhones[senderId].map(PhoneNumberNormalizer.prettyE164)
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

/// A profile color adjusted until it is readable as text. The palette is made for white
/// initials on top of it, so most of its colors are too dark to read on a black background.
enum ReadableTextColor {
    typealias RGB = (r: Double, g: Double, b: Double)

    static let minimumContrast = 4.5

    /// Mixes `rgb` toward white (on black) or black (on white) in small steps, stopping as
    /// soon as it reaches `minimumContrast`, so the result stays close to the original.
    static func adjusted(_ rgb: RGB, onDark: Bool) -> RGB {
        let target = onDark ? 1.0 : 0.0
        for step in 0..<20 {
            let amount = Double(step) / 20
            let mixed: RGB = (
                rgb.r + (target - rgb.r) * amount,
                rgb.g + (target - rgb.g) * amount,
                rgb.b + (target - rgb.b) * amount
            )
            if contrast(mixed, onDark: onDark) >= minimumContrast { return mixed }
        }
        return (target, target, target)
    }

    static func contrast(_ rgb: RGB, onDark: Bool) -> Double {
        let luminance = ProfileBubbleColors.luminance(rgb)
        return onDark ? (luminance + 0.05) / 0.05 : 1.05 / (luminance + 0.05)
    }
}
