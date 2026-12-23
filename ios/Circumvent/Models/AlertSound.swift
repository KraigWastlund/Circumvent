import Foundation

/// A sound new-message notifications can play: one from the server's catalog, or one this
/// person made. Its file sits in Library/Sounds, where iOS looks for the name in a push.
struct AlertSound: Identifiable, Equatable, Sendable {
    var fileName: String
    var name: String
    /// Changes when a catalog sound's file is replaced. Custom sounds never change.
    var version: String?
    var createdAt: Date?

    var id: String { fileName }
    var isCustom: Bool { Self.isCustom(fileName) }

    /// The iPhone's own notification sound, as a choice.
    static let system = "default"
    static let customPrefix = "custom-"
    static let maxCustomSounds = 50
    static let maxNameLength = 40
    /// iOS plays its own sound instead of one that lasts 30 seconds or more.
    static let maxDuration: TimeInterval = 29.5

    static func isCustom(_ fileName: String) -> Bool { fileName.hasPrefix(customPrefix) }

    static func newCustomFileName() -> String { "\(customPrefix)\(UUID().uuidString.lowercased()).caf" }

    /// Keep the same as SOUND_FILE in functions/src/alertSounds.ts.
    static func isFileName(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9_-]{1,80}\\.(caf|wav|aiff)$", options: .regularExpression) != nil
    }

    /// Nil if nothing is left of the name.
    static func cleanName(_ entered: String) -> String? {
        let name = String(entered.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// A catalog document (alertSounds/{file name}).
    init?(catalogFile fileName: String, data: [String: Any]) {
        guard Self.isFileName(fileName), !Self.isCustom(fileName),
              let name = data["name"] as? String, !name.isEmpty else { return nil }
        self.init(fileName: fileName, name: name, version: data["version"] as? String)
    }

    init(fileName: String, name: String, version: String? = nil, createdAt: Date? = nil) {
        self.fileName = fileName
        self.name = name
        self.version = version
        self.createdAt = createdAt
    }
}

/// When a person's sound plays. The raw values are the stored field names.
enum AlertSoundMoment: String, CaseIterable, Sendable {
    /// While Yak Yak is open; the app plays it.
    case foreground
    /// With a notification; iOS plays it.
    case background
}

/// What a sound is being chosen for.
enum AlertSoundTarget: Hashable, Sendable {
    /// Every chat without a sound of its own.
    case allChats
    case chat(String)
    /// Messages from one person, in every chat.
    case person(String, AlertSoundMoment)
    /// Messages from one person in one chat, instead of `person`.
    case personInChat(String, chatId: String, AlertSoundMoment)

    /// Where the choice is in alertSoundSettings/{uid}.
    var path: [String] {
        switch self {
        case .allChats: return ["defaultSound"]
        case .chat(let id): return ["chatSounds", id]
        case .person(let uid, let moment): return ["personSounds", uid, moment.rawValue]
        case .personInChat(let uid, let chatId, let moment):
            return ["chatPersonSounds", chatId, uid, moment.rawValue]
        }
    }
}

/// One person's choices, from alertSoundSettings/{uid}. The onMessageCreated function reads the
/// same document to pick the sound of each push (functions/src/alertSounds.ts).
struct AlertSoundSettings: Equatable, Sendable {
    /// File name or `AlertSound.system`; nil means nothing was chosen.
    var defaultSound: String?
    var chatSounds: [String: String] = [:]
    /// By the other person's uid.
    var personSounds: [String: PersonSounds] = [:]
    /// By chat, then by the other person's uid.
    var chatPersonSounds: [String: [String: PersonSounds]] = [:]
    /// Oldest first.
    var customSounds: [AlertSound] = []

    typealias PersonSounds = [AlertSoundMoment: String]

    init() {}

    /// `date` reads a stored timestamp.
    init(data: [String: Any], date: (Any?) -> Date?) {
        defaultSound = data["defaultSound"] as? String
        chatSounds = (data["chatSounds"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        personSounds = Self.people(data["personSounds"])
        chatPersonSounds = (data["chatPersonSounds"] as? [String: Any] ?? [:])
            .mapValues(Self.people)
            .filter { !$0.value.isEmpty }
        customSounds = (data["customSounds"] as? [String: Any] ?? [:])
            .compactMap { fileName, value -> AlertSound? in
                guard AlertSound.isFileName(fileName), AlertSound.isCustom(fileName),
                      let fields = value as? [String: Any], let name = fields["name"] as? String else { return nil }
                return AlertSound(fileName: fileName, name: name, createdAt: date(fields["createdAt"]))
            }
            .sorted {
                let (left, right) = ($0.createdAt ?? .distantPast, $1.createdAt ?? .distantPast)
                return left == right ? $0.fileName < $1.fileName : left < right
            }
    }

    private static func people(_ value: Any?) -> [String: PersonSounds] {
        (value as? [String: Any] ?? [:]).compactMapValues { value in
            let fields = value as? [String: Any] ?? [:]
            let sounds = AlertSoundMoment.allCases.reduce(into: PersonSounds()) {
                $0[$1] = fields[$1.rawValue] as? String
            }
            return sounds.isEmpty ? nil : sounds
        }
    }

    func choice(for target: AlertSoundTarget) -> String? {
        switch target {
        case .allChats: return defaultSound
        case .chat(let id): return chatSounds[id]
        case .person(let uid, let moment): return personSounds[uid]?[moment]
        case .personInChat(let uid, let chatId, let moment): return chatPersonSounds[chatId]?[uid]?[moment]
        }
    }

    /// Like `choice`, but nil for a sound that was deleted.
    func usableChoice(for target: AlertSoundTarget) -> String? {
        guard let choice = choice(for: target),
              choice == AlertSound.system || AlertSound.isFileName(choice),
              !AlertSound.isCustom(choice) || customSounds.contains(where: { $0.fileName == choice })
        else { return nil }
        return choice
    }

    /// What a message from this person plays while the app is open. Keep the order the same as
    /// alertSoundFor in functions/src/alertSounds.ts, which does this for notifications.
    func foregroundSound(from uid: String, in chatId: String) -> ForegroundSound {
        for target in [AlertSoundTarget.personInChat(uid, chatId: chatId, .foreground), .person(uid, .foreground)] {
            if let choice = usableChoice(for: target) {
                return ForegroundSound(fileName: choice, isForPerson: true)
            }
        }
        return ForegroundSound(fileName: chatSound(chatId), isForPerson: false)
    }

    /// What a chat plays for people without a sound of their own.
    func chatSound(_ chatId: String) -> String {
        usableChoice(for: .chat(chatId)) ?? usableChoice(for: .allChats) ?? AlertSound.system
    }

    /// Everything that uses this sound, which goes back to the default when it is deleted.
    func targets(using fileName: String) -> [AlertSoundTarget] {
        (defaultSound == fileName ? [.allChats] : [])
            + chatSounds.filter { $0.value == fileName }.keys.sorted().map { .chat($0) }
            + personSounds.keys.sorted().flatMap { uid in
                AlertSoundMoment.allCases.map { .person(uid, $0) }
            }.filter { choice(for: $0) == fileName }
            + chatPersonSounds.keys.sorted().flatMap { chatId in
                (chatPersonSounds[chatId] ?? [:]).keys.sorted().flatMap { uid in
                    AlertSoundMoment.allCases.map { .personInChat(uid, chatId: chatId, $0) }
                }
            }.filter { choice(for: $0) == fileName }
    }
}

/// The sound for a message that arrives while the app is open.
struct ForegroundSound: Equatable, Sendable {
    /// Or `AlertSound.system`.
    var fileName: String
    /// Chosen for the sender, not for the chat or as the default.
    var isForPerson: Bool

    enum Playback: Equatable {
        case silent
        /// iOS plays the sound in the push.
        case notification
        /// The app plays the file, or the iPhone's sound for `AlertSound.system`.
        case inApp(String)
    }

    /// `pushSound` is what the server picked for the notification, which can be another sound.
    /// The open chat is silent unless its sender has a sound of their own.
    func playback(pushSound: String?, isChatOpen: Bool) -> Playback {
        if isChatOpen {
            return isForPerson && fileName != AlertSound.system ? .inApp(fileName) : .silent
        }
        if fileName == pushSound, !isForPerson || fileName == AlertSound.system { return .notification }
        return .inApp(fileName)
    }
}

/// Which files in Library/Sounds to download and which to delete.
enum AlertSoundFiles {
    /// `versions` are those of the files on the phone, by name.
    static func toDownload(
        _ sounds: [AlertSound],
        present: Set<String>,
        versions: [String: String]
    ) -> [AlertSound] {
        sounds.filter { sound in
            !present.contains(sound.fileName) || (sound.version != nil && versions[sound.fileName] != sound.version)
        }
    }

    static func toDelete(_ sounds: [AlertSound], present: Set<String>) -> [String] {
        present.subtracting(sounds.map(\.fileName)).filter(AlertSound.isFileName).sorted()
    }
}
