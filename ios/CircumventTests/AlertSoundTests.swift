import AVFoundation
import FirebaseFirestore
import XCTest
@testable import Circumvent

final class AlertSoundTests: XCTestCase {
    // MARK: Choices

    func testReadsSettings() {
        let settings = AlertSoundSettings(data: [
            "defaultSound": "chime.wav",
            "chatSounds": ["family": "custom-b.caf", "work": "default", "bad": 3] as [String: Any],
            "customSounds": [
                "custom-b.caf": ["name": "Dog", "createdAt": Date(timeIntervalSince1970: 20)] as [String: Any],
                "custom-a.caf": ["name": "Cat", "createdAt": Date(timeIntervalSince1970: 30)] as [String: Any],
                "chime.wav": ["name": "Not custom"],
                "custom-c.caf": "broken",
            ] as [String: Any],
        ]) { $0 as? Date }
        XCTAssertEqual(settings.choice(for: .allChats), "chime.wav")
        XCTAssertEqual(settings.choice(for: .chat("family")), "custom-b.caf")
        XCTAssertEqual(settings.choice(for: .chat("work")), AlertSound.system)
        XCTAssertNil(settings.choice(for: .chat("bad")))
        XCTAssertNil(settings.choice(for: .chat("other")))
        XCTAssertEqual(settings.customSounds.map(\.name), ["Dog", "Cat"])
        XCTAssertEqual(AlertSoundSettings(data: [:]) { _ in nil }, AlertSoundSettings())
    }

    func testDeletingASoundResetsEverythingThatUsedIt() throws {
        var settings = AlertSoundSettings()
        settings.defaultSound = "custom-a.caf"
        settings.chatSounds = ["one": "custom-a.caf", "two": "chime.wav", "three": "custom-a.caf"]
        let targets = settings.targets(using: "custom-a.caf")
        XCTAssertEqual(targets, [.allChats, .chat("one"), .chat("three")])

        let fields = AlertSoundRepository.fields(nil, for: targets)
        XCTAssertTrue(fields["defaultSound"] is FieldValue)
        let chats = try XCTUnwrap(fields["chatSounds"] as? [String: Any])
        XCTAssertEqual(chats.keys.sorted(), ["one", "three"])
        // An empty map would wipe the stored choices.
        XCTAssertNil(AlertSoundRepository.fields(nil, for: [.allChats])["chatSounds"])
        XCTAssertTrue(AlertSoundRepository.fields(nil, for: []).isEmpty)
    }

    // MARK: People

    private func peopleSettings() -> AlertSoundSettings {
        AlertSoundSettings(data: [
            "defaultSound": "chime.wav",
            "chatSounds": ["family": "bell.wav"],
            "personSounds": [
                "brenda": ["foreground": "custom-a.caf", "background": "knock.wav"],
                "eve": ["foreground": "custom-gone.caf"],
                "bad": "knock.wav",
                "empty": [String: Any](),
            ] as [String: Any],
            "chatPersonSounds": [
                "family": ["brenda": ["foreground": "drops.wav"], "logan": ["background": "custom-a.caf"]],
                "work": ["brenda": ["foreground": "default"]],
            ] as [String: Any],
            "customSounds": ["custom-a.caf": ["name": "Dog"]],
        ]) { $0 as? Date }
    }

    func testReadsPeoplesSounds() {
        let settings = peopleSettings()
        XCTAssertEqual(settings.personSounds.keys.sorted(), ["brenda", "eve"])
        XCTAssertEqual(settings.choice(for: .person("brenda", .background)), "knock.wav")
        XCTAssertEqual(settings.choice(for: .personInChat("brenda", chatId: "family", .foreground)), "drops.wav")
        XCTAssertNil(settings.choice(for: .personInChat("brenda", chatId: "family", .background)))
        XCTAssertNil(settings.usableChoice(for: .person("eve", .foreground)))
    }

    // The same order as functions/test/alertSounds.test.ts.
    func testForegroundSoundOfTheSender() {
        let settings = peopleSettings()
        func sound(_ uid: String, _ chatId: String) -> ForegroundSound {
            settings.foregroundSound(from: uid, in: chatId)
        }
        XCTAssertEqual(sound("brenda", "other"), ForegroundSound(fileName: "custom-a.caf", isForPerson: true))
        XCTAssertEqual(sound("brenda", "family"), ForegroundSound(fileName: "drops.wav", isForPerson: true))
        XCTAssertEqual(sound("brenda", "work"), ForegroundSound(fileName: "default", isForPerson: true))
        // Only a background sound, or a deleted one: the chat's, then the default.
        XCTAssertEqual(sound("logan", "family"), ForegroundSound(fileName: "bell.wav", isForPerson: false))
        XCTAssertEqual(sound("eve", "other"), ForegroundSound(fileName: "chime.wav", isForPerson: false))
        XCTAssertEqual(
            AlertSoundSettings().foregroundSound(from: "eve", in: "other"),
            ForegroundSound(fileName: "default", isForPerson: false)
        )
    }

    func testWhoPlaysTheForegroundSound() {
        let own = ForegroundSound(fileName: "bell.wav", isForPerson: true)
        XCTAssertEqual(own.playback(pushSound: "bell.wav", isChatOpen: false), .inApp("bell.wav"))
        XCTAssertEqual(own.playback(pushSound: "knock.wav", isChatOpen: true), .inApp("bell.wav"))

        let chat = ForegroundSound(fileName: "bell.wav", isForPerson: false)
        XCTAssertEqual(chat.playback(pushSound: "bell.wav", isChatOpen: false), .notification)
        // The push has the sender's notification sound, which isn't for the open app.
        XCTAssertEqual(chat.playback(pushSound: "knock.wav", isChatOpen: false), .inApp("bell.wav"))
        XCTAssertEqual(chat.playback(pushSound: "bell.wav", isChatOpen: true), .silent)

        let system = ForegroundSound(fileName: AlertSound.system, isForPerson: true)
        XCTAssertEqual(system.playback(pushSound: "default", isChatOpen: false), .notification)
        XCTAssertEqual(system.playback(pushSound: "knock.wav", isChatOpen: false), .inApp("default"))
        XCTAssertEqual(system.playback(pushSound: "default", isChatOpen: true), .silent)
    }

    func testDeletingASoundClearsPeopleThatUsedIt() throws {
        let targets = peopleSettings().targets(using: "custom-a.caf")
        XCTAssertEqual(targets, [
            .person("brenda", .foreground), .personInChat("logan", chatId: "family", .background),
        ])
        let fields = AlertSoundRepository.fields(nil, for: targets)
        XCTAssertEqual(fields.keys.sorted(), ["chatPersonSounds", "personSounds"])
        let people = try XCTUnwrap(fields["personSounds"] as? [String: [String: Any]])
        XCTAssertEqual(people["brenda"]?.keys.sorted(), ["foreground"])
        XCTAssertTrue(people["brenda"]?["foreground"] is FieldValue)
    }

    func testSavesOnlyTheChosenField() throws {
        let fields = AlertSoundRepository.fields("bell.wav", for: [
            .personInChat("brenda", chatId: "family", .foreground),
            .personInChat("logan", chatId: "family", .background),
        ])
        XCTAssertEqual(
            fields["chatPersonSounds"] as? [String: [String: [String: String]]],
            ["family": ["brenda": ["foreground": "bell.wav"], "logan": ["background": "bell.wav"]]]
        )
    }

    func testReadsSenderAndSoundFromAPush() {
        let push: [AnyHashable: Any] = ["senderId": "brenda", "aps": ["sound": "bell.wav"]]
        XCTAssertEqual(NotificationRouting.senderId(from: push), "brenda")
        XCTAssertEqual(NotificationRouting.sound(from: push), "bell.wav")
        XCTAssertNil(NotificationRouting.senderId(from: ["senderId": ""]))
        XCTAssertNil(NotificationRouting.sound(from: [:]))
    }

    // The same names as functions/test/alertSounds.test.ts.
    func testFileNamesMatchTheServer() {
        XCTAssertTrue(AlertSound.isFileName("chime.wav"))
        XCTAssertTrue(AlertSound.isFileName(AlertSound.newCustomFileName()))
        for bad in ["../x.caf", "a.mp3", "", ".caf", "a/b.wav", "\(String(repeating: "a", count: 81)).wav"] {
            XCTAssertFalse(AlertSound.isFileName(bad), bad)
        }
        XCTAssertNil(AlertSound(catalogFile: "custom-x.caf", data: ["name": "Sneaky"]))
        XCTAssertNil(AlertSound(catalogFile: "chime.wav", data: [:]))
    }

    func testStoragePaths() {
        XCTAssertEqual(AlertSoundRepository.path("chime.wav", uid: "me"), "alertSounds/chime.wav")
        XCTAssertEqual(AlertSoundRepository.path("custom-1.caf", uid: "me"), "customAlertSounds/me/custom-1.caf")
    }

    func testNames() {
        XCTAssertEqual(AlertSound.cleanName("  Dog \n"), "Dog")
        XCTAssertNil(AlertSound.cleanName("   "))
        XCTAssertEqual(AlertSound.cleanName(String(repeating: "a", count: 60))?.count, 40)
    }

    // MARK: Files

    func testDownloadsNewAndReplacedSoundsAndDeletesRemovedOnes() {
        let sounds = [
            AlertSound(fileName: "same.wav", name: "Same", version: "1"),
            AlertSound(fileName: "replaced.wav", name: "Replaced", version: "2"),
            AlertSound(fileName: "new.wav", name: "New", version: "1"),
            AlertSound(fileName: "custom-a.caf", name: "Mine"),
        ]
        let present: Set = ["same.wav", "replaced.wav", "custom-a.caf", "custom-gone.caf", "removed.wav", "notes.txt"]
        XCTAssertEqual(
            AlertSoundFiles.toDownload(sounds, present: present, versions: ["same.wav": "1", "replaced.wav": "1"])
                .map(\.fileName),
            ["replaced.wav", "new.wav"]
        )
        XCTAssertEqual(AlertSoundFiles.toDelete(sounds, present: present), ["custom-gone.caf", "removed.wav"])
    }

    // MARK: Converting

    private func makeTone(seconds: Double, rate: Double, channels: AVAudioChannelCount) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16,
        ])
        let frames = AVAudioFrameCount(seconds * rate)
        guard frames > 0 else { return url }
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        // Only the last channel has sound, so dropping channels instead of mixing them shows.
        let samples = try XCTUnwrap(buffer.floatChannelData)[Int(channels) - 1]
        for frame in 0..<Int(frames) { samples[frame] = sinf(Float(frame) * 0.06) * 0.8 }
        try file.write(from: buffer)
        return url
    }

    private func convert(_ url: URL) throws -> AlertSoundConverter.Output {
        let output = try AlertSoundConverter.convert(url)
        addTeardownBlock { try? FileManager.default.removeItem(at: output.fileURL) }
        return output
    }

    func testConvertsToAFormatNotificationsAccept() throws {
        let output = try convert(makeTone(seconds: 1.5, rate: 48_000, channels: 2))
        XCTAssertEqual(output.duration, 1.5, accuracy: 0.05)
        XCTAssertFalse(output.isTrimmed)

        let file = try AVAudioFile(forReading: output.fileURL)
        XCTAssertEqual(output.fileURL.pathExtension, "caf")
        XCTAssertEqual(file.fileFormat.settings[AVFormatIDKey] as? UInt32, kAudioFormatLinearPCM)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertEqual(Double(file.length) / file.fileFormat.sampleRate, 1.5, accuracy: 0.05)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
        ))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: Int(buffer.frameLength))
        XCTAssertGreaterThan(samples.map(abs).max() ?? 0, 0.2)
    }

    func testTrimsLongSoundsToUnder30Seconds() throws {
        let output = try convert(makeTone(seconds: 40, rate: 22_050, channels: 1))
        XCTAssertTrue(output.isTrimmed)
        XCTAssertEqual(output.duration, AlertSound.maxDuration, accuracy: 0.01)
        let file = try AVAudioFile(forReading: output.fileURL)
        XCTAssertLessThan(Double(file.length) / file.fileFormat.sampleRate, 30)
        // Under the 5 MB the Storage rules allow.
        let size = try XCTUnwrap(output.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(size, 5 * 1024 * 1024)
    }

    func testRejectsFilesWithoutSound() throws {
        XCTAssertThrowsError(try convert(makeTone(seconds: 0, rate: 44_100, channels: 1)))
        let text = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp3")
        try Data("not audio".utf8).write(to: text)
        addTeardownBlock { try? FileManager.default.removeItem(at: text) }
        XCTAssertThrowsError(try convert(text))
    }
}
