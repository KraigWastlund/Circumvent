import Foundation
import FirebaseFirestore

enum FirestoreMapper {
    static func date(from value: Any?) -> Date? {
        if let timestamp = value as? Timestamp {
            return timestamp.dateValue()
        }
        if let date = value as? Date {
            return date
        }
        return nil
    }

    static func int(from value: Any?) -> Int? {
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let double = value as? Double, double.isFinite { return Int(double) }
        return nil
    }

    static func double(from value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }

    static func stringMap(_ value: Any?) -> [String: String] {
        guard let raw = value as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        for (key, item) in raw {
            if let string = item as? String {
                result[key] = string
            }
        }
        return result
    }

    /// When the person of a `chats/{chatId}/typing/{uid}` document last typed.
    static func typingAt(_ data: [String: Any]) -> Date? {
        date(from: data["updatedAt"])
    }

    static func dateMap(_ value: Any?) -> [String: Date] {
        guard let raw = value as? [String: Any] else { return [:] }
        var result: [String: Date] = [:]
        for (key, item) in raw {
            if let date = date(from: item) {
                result[key] = date
            }
        }
        return result
    }

    static func boolMap(_ value: Any?) -> [String: Bool] {
        guard let raw = value as? [String: Any] else { return [:] }
        var result: [String: Bool] = [:]
        for (key, item) in raw {
            if let flag = item as? Bool {
                result[key] = flag
            }
        }
        return result
    }

    static func tapbackMap(_ value: Any?) -> [String: Tapback] {
        guard let raw = value as? [String: String] else { return [:] }
        var tapbacks: [String: Tapback] = [:]
        for (uid, wire) in raw {
            if let tapback = Tapback.fromWire(wire) {
                tapbacks[uid] = tapback
            }
        }
        return tapbacks
    }

    static func chat(id: String, data: [String: Any], keys: ChatKeys = .shared) -> Chat? {
        guard
            let memberIds = data["memberIds"] as? [String],
            let createdBy = data["createdBy"] as? String,
            let createdAt = date(from: data["createdAt"]),
            let updatedAt = date(from: data["updatedAt"])
        else {
            return nil
        }

        let typingAt = dateMap(data["typingAt"] ?? data["typing"])
        return Chat(
            id: id,
            memberIds: memberIds,
            isGroup: data["isGroup"] as? Bool ?? (memberIds.count > 2 || (data["title"] as? String)?.isEmpty == false),
            dmKey: data["dmKey"] as? String,
            title: data["title"] as? String,
            createdBy: createdBy,
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastMessageText: (data["lastMessageText"] as? String).map { keys.open($0, chatId: id) ?? "New message" },
            lastMessageSenderId: data["lastMessageSenderId"] as? String,
            lastMessageAt: date(from: data["lastMessageAt"]),
            typingUserIds: Array(typingAt.keys).sorted(),
            typingAt: typingAt,
            lastReadAt: dateMap(data["lastReadAt"]),
            markedUnreadAt: dateMap(data["markedUnreadAt"]),
            hiddenAt: dateMap(data["hiddenAt"]),
            mutedBy: boolMap(data["mutedBy"]),
            memberDisplayNames: stringMap(data["memberDisplayNames"]),
            threadStyle: (data["threadStyle"] as? String).flatMap(ThreadStyle.init(rawValue:)),
            backgroundPath: ChatBackgroundPaths.validated(data["backgroundPath"], chatId: id),
            backgroundArea: BackgroundArea(wire: data["backgroundArea"], path: data["backgroundPath"] as? String)
        )
    }

    static func groupInvite(data: [String: Any]) -> GroupInvite? {
        guard
            let chatId = data["chatId"] as? String, !chatId.isEmpty,
            let uid = data["uid"] as? String,
            let invitedBy = data["invitedBy"] as? String,
            let createdAt = date(from: data["createdAt"])
        else {
            return nil
        }
        return GroupInvite(
            chatId: chatId,
            uid: uid,
            invitedBy: invitedBy,
            inviterName: data["inviterName"] as? String,
            title: data["title"] as? String,
            createdAt: createdAt
        )
    }

    /// Whether a message was written on this device and the server does not have it yet.
    /// `rawData` must be read without estimated server timestamps: `createdAt` is then null
    /// until the server sets it. Unlike `hasPendingWrites`, this stays false for a delivered
    /// message that only has a reaction or an edit waiting to be sent.
    static func isAwaitingServer(rawData: [String: Any]) -> Bool {
        rawData["createdAt"] is NSNull
    }

    /// Text that can't be decrypted (yet) becomes nil, which shows as "New message".
    static func message(
        id: String, chatId: String, data: [String: Any], isSending: Bool = false, keys: ChatKeys = .shared
    ) -> Message? {
        guard
            let senderId = data["senderId"] as? String,
            let typeRaw = data["type"] as? String,
            let type = MessageType(rawValue: typeRaw),
            let createdAt = date(from: data["createdAt"])
        else {
            return nil
        }

        if data["deleted"] as? Bool == true {
            // Tombstone: ignore any content that might linger so nothing deleted is shown.
            return Message(
                id: id,
                chatId: chatId,
                senderId: senderId,
                type: type,
                createdAt: createdAt,
                isDeleted: true,
                deletedAt: date(from: data["deletedAt"]),
                deletedBy: data["deletedBy"] as? String,
                isSending: isSending
            )
        }

        let poll = type == .text ? PollMessage.decode(data[PollMessage.field], open: { keys.open($0, chatId: chatId) }) : nil
        let tapbacks = tapbackMap(data["reactions"] ?? data["tapbacks"])

        let readReceipts = dateMap(data["readBy"]).map { ReadReceipt(userId: $0.key, readAt: $0.value) }
            .sorted { $0.userId < $1.userId }

        return Message(
            id: id,
            chatId: chatId,
            senderId: senderId,
            type: type,
            text: (data["text"] as? String).flatMap { keys.open($0, chatId: chatId) },
            formatting: type == .text ? MessageFormatting(wire: data["formatting"]) : nil,
            effect: type == .text ? MessageEffect(wire: data[MessageEffect.field]) : nil,
            mediaPath: data["mediaPath"] as? String,
            thumbnailPath: data["thumbnailPath"] as? String,
            contentType: data["contentType"] as? String,
            width: int(from: data["width"]),
            height: int(from: data["height"]),
            durationSeconds: double(from: data["durationSeconds"]),
            sizeBytes: int(from: data["sizeBytes"]),
            waveform: type == .audio ? VoiceWaveform.decode(data["waveform"] as? String) : nil,
            gif: type == .text ? GifMessage.decode(data[GifMessage.field]) : nil,
            poll: poll,
            pollVotes: PollMessage.decodeVotes(data[PollMessage.votesField], for: poll),
            game: type == .text ? GameCard.decode(data[GameCard.field]) : nil,
            replyToId: MessageReply.decode(data[MessageReply.field]),
            mentions: type == .text ? MessageMentions.decode(data[MessageMentions.field]) : [:],
            list: type == .listChange ? SharedListLink(message: data) : nil,
            createdAt: createdAt,
            editedAt: date(from: data["editedAt"]),
            tapbacks: tapbacks,
            readReceipts: readReceipts,
            playedAt: type == .audio ? dateMap(data["playedBy"]) : [:],
            isSending: isSending
        )
    }

    /// - Parameter id: The bookmarked message's ID, which is also the bookmark's.
    static func bookmark(id: String, data: [String: Any]) -> MessageBookmark? {
        guard let chatId = data["chatId"] as? String, !chatId.isEmpty,
              let createdAt = date(from: data["createdAt"]) else { return nil }
        return MessageBookmark(id: id, chatId: chatId, createdAt: createdAt)
    }

    /// Unknown column counts, such as from a later version, fall back to the default.
    static func pinnedChats(_ data: [String: Any]) -> PinnedChats {
        var pins = PinnedChats()
        for case let id as String in data[PinnedChatsRepository.chatIdsField] as? [Any] ?? [] where !id.isEmpty {
            pins.setPinned(true, chatId: id)
        }
        if let columns = data[PinnedChatsRepository.columnsField] as? Int, PinnedChats.columnChoices.contains(columns) {
            pins.columns = columns
        }
        return pins
    }

    /// - Parameter id: The pinned message's ID, which is also the pin's.
    static func pin(id: String, data: [String: Any]) -> MessagePin? {
        guard let pinnedBy = data["pinnedBy"] as? String,
              let pinnedAt = date(from: data["pinnedAt"]) else { return nil }
        return MessagePin(id: id, pinnedBy: pinnedBy, pinnedAt: pinnedAt)
    }

    static func userProfile(id: String, data: [String: Any]) -> UserProfile? {
        guard
            let phoneNumber = data["phoneNumber"] as? String,
            let displayName = data["displayName"] as? String,
            let createdAt = date(from: data["createdAt"]),
            let updatedAt = date(from: data["updatedAt"])
        else {
            return nil
        }
        return UserProfile(
            uid: data["uid"] as? String ?? id,
            phoneNumber: phoneNumber,
            displayName: displayName,
            chatDisplayName: data["chatDisplayName"] as? String,
            avatarColor: data["avatarColor"] as? String ?? AvatarPalette.colors[0],
            bubbleTextColor: data["bubbleTextColor"] as? String,
            photoURL: data["photoURL"] as? String,
            fcmTokens: stringMap(data["fcmTokens"]),
            reactionCounts: reactionCounts(data["reactionCounts"]),
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private static func reactionCounts(_ value: Any?) -> [Tapback: Int] {
        var counts: [Tapback: Int] = [:]
        for (key, count) in value as? [String: Any] ?? [:] {
            guard let tapback = Tapback.fromWire(key),
                  let count = (count as? NSNumber)?.intValue, count > 0 else { continue }
            counts[tapback] = count
        }
        return counts
    }

    static func publicProfile(id: String, data: [String: Any]) -> PublicProfile? {
        guard let displayName = data["displayName"] as? String else { return nil }
        return PublicProfile(
            uid: data["uid"] as? String ?? id,
            displayName: displayName,
            chatDisplayName: data["chatDisplayName"] as? String,
            avatarColor: data["avatarColor"] as? String ?? AvatarPalette.colors[0],
            bubbleTextColor: data["bubbleTextColor"] as? String,
            photoURL: data["photoURL"] as? String,
            updatedAt: date(from: data["updatedAt"]) ?? Date()
        )
    }

    static func phoneLookup(e164: String, data: [String: Any]) -> PhoneLookup? {
        guard
            let uid = data["uid"] as? String,
            let displayName = data["displayName"] as? String
        else {
            return nil
        }
        return PhoneLookup(e164: e164, uid: uid, displayName: displayName)
    }
}
