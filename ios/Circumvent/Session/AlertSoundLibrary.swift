import Foundation
import Observation
import FirebaseFirestore

/// The alert sounds and choices of the signed-in person. Keeps the files in Library/Sounds the
/// same as on the server, because iOS can only play a push's sound from there (or from the app
/// itself) and uses its own sound when the file is missing.
@MainActor
@Observable
final class AlertSoundLibrary {
    static let shared = AlertSoundLibrary()

    /// In the server's order.
    private(set) var catalog: [AlertSound] = []
    private(set) var settings = AlertSoundSettings()
    private(set) var hasLoadError = false
    /// Both are loaded, maybe from the phone's cache.
    var isLoaded: Bool { hasCatalog && hasSettings }
    /// Why the last choice, rename or delete wasn't saved.
    var saveError: String?

    private var hasCatalog = false
    private var hasSettings = false
    @ObservationIgnored private var isCatalogFromServer = false
    @ObservationIgnored private var isSettingsFromServer = false
    /// Alert sounds are part of Yak Yak Plus.
    @ObservationIgnored private var plus = PlusStatus.checking
    @ObservationIgnored private var uid: String?
    @ObservationIgnored private var listeners: [ListenerRegistration] = []
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var needsSync = false
    @ObservationIgnored private let repository = AlertSoundRepository()

    private static let versionsKey = "alertSounds.versions"

    private init() {}

    // MARK: Listening

    /// Call when the signed-in person changes; nil when nobody is signed in.
    func setUser(_ newUid: String?) {
        guard newUid != uid else { return retryIfNeeded() }
        stopListening()
        uid = newUid
        catalog = []
        settings = AlertSoundSettings()
        saveError = nil
        listen()
    }

    /// Starts again after a listener failed, and gets files that didn't download.
    func retryIfNeeded() {
        if hasLoadError {
            stopListening()
            listen()
        } else {
            sync()
        }
    }

    /// Without Plus the files leave the phone, so iOS plays its own sound instead. The choices and
    /// the sounds people made stay on the server and come back with Plus.
    func setPlus(_ status: PlusStatus) {
        guard status != plus else { return }
        plus = status
        sync()
    }

    /// Sounds people made stay private: they leave the phone when their maker signs out.
    func forgetCustomSounds() {
        setUser(nil)
        for fileName in Self.filesOnPhone() where AlertSound.isCustom(fileName) {
            try? FileManager.default.removeItem(at: Self.fileURL(fileName))
        }
    }

    private func listen() {
        guard let uid else { return }
        listeners = [
            repository.listenToCatalog { [weak self] sounds, isServerCopy in
                MainActor.assumeIsolated {
                    guard let self, self.uid == uid else { return }
                    if self.catalog != sounds { self.catalog = sounds }
                    if !self.hasCatalog { self.hasCatalog = true }
                    self.isCatalogFromServer = isServerCopy
                    self.sync()
                }
            } onError: { [weak self] in
                MainActor.assumeIsolated { self?.listenerFailed(uid: uid) }
            },
            repository.listenToSettings(uid: uid) { [weak self] settings, isServerCopy in
                MainActor.assumeIsolated {
                    guard let self, self.uid == uid else { return }
                    if self.settings != settings { self.settings = settings }
                    if !self.hasSettings { self.hasSettings = true }
                    self.isSettingsFromServer = isServerCopy
                    self.sync()
                }
            } onError: { [weak self] in
                MainActor.assumeIsolated { self?.listenerFailed(uid: uid) }
            }
        ]
    }

    private func listenerFailed(uid: String) {
        guard self.uid == uid else { return }
        hasLoadError = true
    }

    private func stopListening() {
        listeners.forEach { $0.remove() }
        listeners = []
        hasCatalog = false
        hasSettings = false
        isCatalogFromServer = false
        isSettingsFromServer = false
        hasLoadError = false
        syncTask?.cancel()
        syncTask = nil
        needsSync = false
    }

    // MARK: Showing

    var sounds: [AlertSound] { catalog + settings.customSounds }

    func sound(named fileName: String?) -> AlertSound? {
        sounds.first { $0.fileName == fileName }
    }

    /// The name of what chats without their own sound play. A sound that is no longer offered
    /// plays as the iPhone's own.
    var defaultName: String {
        sound(named: settings.defaultSound)?.name ?? "iPhone Default"
    }

    /// Shown next to "Alert Sound" in Settings and Chat info, and in a person's profile.
    func summary(for target: AlertSoundTarget) -> String {
        guard isLoaded else { return "" }
        if target == .allChats { return defaultName }
        guard let choice = settings.usableChoice(for: target) else { return fallback(for: target).name }
        return sound(named: choice)?.name ?? "iPhone Default"
    }

    /// What plays without a choice for `target`: its name, and the sound's when that is known.
    func fallback(for target: AlertSoundTarget) -> (name: String, sound: String?) {
        switch target {
        case .allChats, .chat:
            return ("Default", defaultName)
        case .person:
            return ("Chat's Sound", nil)
        case .personInChat(let uid, let chatId, let moment):
            if let choice = settings.usableChoice(for: .person(uid, moment)) {
                return ("Same as All Chats", sound(named: choice)?.name ?? "iPhone Default")
            }
            return ("Chat's Sound", sound(named: settings.chatSound(chatId))?.name ?? "iPhone Default")
        }
    }

    // MARK: Playing while the app is open

    /// nil when there are no choices to go by: they aren't loaded, or need Plus. iOS then plays the
    /// notification's sound as usual.
    func foregroundSound(from uid: String, in chatId: String) -> ForegroundSound? {
        guard hasSettings, plus != .free else { return nil }
        return settings.foregroundSound(from: uid, in: chatId)
    }

    /// The sound's file if it is on the phone.
    static func downloadedFile(_ fileName: String) -> URL? {
        guard AlertSound.isFileName(fileName) else { return nil }
        let url = fileURL(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Changing

    /// The listener shows a choice at once, also offline, and takes it back if the server says no.
    func choose(_ choice: String?, for target: AlertSoundTarget) {
        guard choice != settings.choice(for: target) else { return }
        save { try await $0.setSound(choice, for: target, uid: $1) }
    }

    func rename(_ sound: AlertSound, to entered: String) {
        guard sound.isCustom, let name = AlertSound.cleanName(entered), name != sound.name else { return }
        save { try await $0.renameCustomSound(sound.fileName, to: name, uid: $1) }
    }

    func delete(_ sound: AlertSound) {
        guard sound.isCustom else { return }
        let targets = settings.targets(using: sound.fileName)
        save {
            try await $0.removeCustomSound(sound.fileName, usedFor: targets, uid: $1)
            await $0.deleteCustomFile(sound.fileName, uid: $1)
        }
    }

    private func save(_ operation: @escaping (AlertSoundRepository, String) async throws -> Void) {
        guard let uid else { return }
        saveError = nil
        Task {
            do {
                try await operation(repository, uid)
            } catch {
                guard self.uid == uid else { return }
                saveError = "Your change wasn't saved. Check your connection and try again."
            }
        }
    }

    enum AddError: LocalizedError {
        case signedOut
        case tooMany
        case failed

        var errorDescription: String? {
            switch self {
            case .signedOut: return "You're signed out."
            case .tooMany: return "You can have up to \(AlertSound.maxCustomSounds) sounds. Delete one first."
            case .failed: return "The sound wasn't saved. Check your connection and try again."
            }
        }
    }

    /// Uploads a converted file as a new private sound and chooses it for `target`.
    func add(_ file: URL, name: String, for target: AlertSoundTarget) async throws {
        guard let uid else { throw AddError.signedOut }
        guard settings.customSounds.count < AlertSound.maxCustomSounds else { throw AddError.tooMany }
        let sound = AlertSound(fileName: AlertSound.newCustomFileName(), name: name)
        do {
            let data = try Data(contentsOf: file)
            try await repository.upload(data, fileName: sound.fileName, uid: uid)
            guard self.uid == uid else { throw AddError.signedOut }
            try Self.store(data, as: sound)
            do {
                try await repository.addCustomSound(sound, for: target, uid: uid)
            } catch {
                await repository.deleteCustomFile(sound.fileName, uid: uid)
                throw error
            }
        } catch {
            throw error as? AddError ?? .failed
        }
    }

    // MARK: Files

    /// The sound's file, downloaded first if it isn't on the phone yet.
    func file(for sound: AlertSound) async throws -> URL {
        let url = Self.fileURL(sound.fileName)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let uid else { throw AddError.signedOut }
        try await download(sound, uid: uid)
        return url
    }

    private func download(_ sound: AlertSound, uid: String) async throws {
        let data = try await repository.download(sound.fileName, uid: uid)
        // Signed out meanwhile: a private sound must not come back.
        guard self.uid == uid else { throw CancellationError() }
        try Self.store(data, as: sound)
    }

    /// Runs one at a time, and again if something changed meanwhile. What fails is tried again
    /// after the next change, or when the app comes to the foreground.
    private func sync() {
        guard isLoaded, plus != .checking, let uid else { return }
        guard syncTask == nil else {
            needsSync = true
            return
        }
        needsSync = false
        let hasPlus = plus == .active
        let sounds = hasPlus ? sounds : []
        let present = Self.filesOnPhone()
        // Not from a cached copy, which could be missing sounds.
        if !hasPlus || (isCatalogFromServer && isSettingsFromServer) {
            for fileName in AlertSoundFiles.toDelete(sounds, present: present) {
                try? FileManager.default.removeItem(at: Self.fileURL(fileName))
            }
        }
        let missing = AlertSoundFiles.toDownload(sounds, present: present, versions: Self.versions)
        guard !missing.isEmpty else { return }
        syncTask = Task { [weak self] in
            for sound in missing {
                guard !Task.isCancelled else { return }
                // Plus ended meanwhile.
                guard self?.plus == .active else { break }
                try? await self?.download(sound, uid: uid)
            }
            guard !Task.isCancelled, let self else { return }
            self.syncTask = nil
            if self.needsSync { self.sync() }
        }
    }

    private static var directory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    private static func fileURL(_ fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    private static func filesOnPhone() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
    }

    private static var versions: [String: String] {
        UserDefaults.standard.dictionary(forKey: versionsKey) as? [String: String] ?? [:]
    }

    private static func store(_ data: Data, as sound: AlertSound) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL(sound.fileName), options: .atomic)
        guard let version = sound.version else { return }
        var versions = versions
        versions[sound.fileName] = version
        UserDefaults.standard.set(versions, forKey: versionsKey)
    }
}
