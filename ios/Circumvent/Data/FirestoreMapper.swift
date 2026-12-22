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

    static func chat(id: String, data: [String: Any]) -> Chat? {
        guard
            let memberIds = data["memberIds"] as? [String],
            let createdBy = data["createdBy"] as? String,
            let createdAt = date(from: data["createdAt"]),
            let updatedAt = date(from: data["updatedAt"])
        else {
            return nil
        }

        let typingAt = dateMap(data["typing"] ?? data["typingAt"])
        return Chat(
            id: id,
            memberIds: memberIds,
            memberPhones: stringMap(data["memberPhones"]),
            isGroup: data["isGroup"] as? Bool ?? (memberIds.count > 2 || (data["title"] as? String)?.isEmpty == false),
            dmKey: data["dmKey"] as? String,
            title: data["title"] as? String,
            createdBy: createdBy,
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastMessageText: data["lastMessageText"] as? String,
            lastMessageSenderId: data["lastMessageSenderId"] as? String,
            lastMessageAt: date(from: data["lastMessageAt"]),
            typingUserIds: Array(typingAt.keys).sorted(),
            typingAt: typingAt,
            lastReadAt: dateMap(data["lastReadAt"])
        )
    }

    static func message(id: String, chatId: String, data: [String: Any]) -> Message? {
        guard
            let senderId = data["senderId"] as? String,
            let typeRaw = data["type"] as? String,
            let type = MessageType(rawValue: typeRaw),
            let createdAt = date(from: data["createdAt"])
        else {
            return nil
        }

        var tapbacks: [String: Tapback] = [:]
        if let raw = data["tapbacks"] as? [String: String] {
            for (uid, value) in raw {
                if let tapback = Tapback(rawValue: value) {
                    tapbacks[uid] = tapback
                }
            }
        }

        let readReceipts = dateMap(data["readBy"]).map { ReadReceipt(userId: $0.key, readAt: $0.value) }
            .sorted { $0.userId < $1.userId }

        return Message(
            id: id,
            chatId: chatId,
            senderId: senderId,
            type: type,
            text: data["text"] as? String,
            mediaPath: data["mediaPath"] as? String,
            createdAt: createdAt,
            tapbacks: tapbacks,
            readReceipts: readReceipts
        )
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
            avatarColor: data["avatarColor"] as? String ?? AvatarPalette.colors[0],
            photoURL: data["photoURL"] as? String,
            fcmTokens: stringMap(data["fcmTokens"]),
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    static func publicProfile(id: String, data: [String: Any]) -> PublicProfile? {
        guard let displayName = data["displayName"] as? String else { return nil }
        return PublicProfile(
            uid: data["uid"] as? String ?? id,
            displayName: displayName,
            avatarColor: data["avatarColor"] as? String ?? AvatarPalette.colors[0],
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
