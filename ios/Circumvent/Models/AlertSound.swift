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

/// What a sound is being chosen for.
enum AlertSoundTarget: Hashable, Sendable {
    /// Every chat without a sound of its own.
    case allChats
    case chat(String)
}

/// One person's choices, from alertSoundSettings/{uid}. The onMessageCreated function reads the
/// same document to pick the sound of each push (functions/src/alertSounds.ts).
struct AlertSoundSettings: Equatable, Sendable {
    /// File name or `AlertSound.system`; nil means nothing was chosen.
    var defaultSound: String?
    var chatSounds: [String: String] = [:]
    /// Oldest first.
    var customSounds: [AlertSound] = []

    init() {}

    /// `date` reads a stored timestamp.
    init(data: [String: Any], date: (Any?) -> Date?) {
        defaultSound = data["defaultSound"] as? String
        chatSounds = (data["chatSounds"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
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

    func choice(for target: AlertSoundTarget) -> String? {
        switch target {
        case .allChats: return defaultSound
        case .chat(let id): return chatSounds[id]
        }
    }

    /// Everything that uses this sound, which goes back to the default when it is deleted.
    func targets(using fileName: String) -> [AlertSoundTarget] {
        (defaultSound == fileName ? [.allChats] : [])
            + chatSounds.filter { $0.value == fileName }.keys.sorted().map { .chat($0) }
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
