import AudioToolbox
import Foundation

/// Plays the sound of a message that arrives while the app is open. Uses system sounds, which,
/// like a notification, follow the silent switch and ringer volume, vibrate, and leave the audio
/// session of a voice message being played or recorded alone.
@MainActor
final class InAppAlertSound {
    static let shared = InAppAlertSound()

    /// The "Tri-tone" text sound, for the iPhone's own: iOS has no way to play the one chosen
    /// in its settings.
    private static let systemSound: SystemSoundID = 1007

    private var playing: SystemSoundID?

    private init() {}

    /// A sound that isn't on the phone plays as the iPhone's own.
    func play(_ fileName: String) {
        stop()
        guard let url = AlertSoundLibrary.downloadedFile(fileName), let sound = Self.load(url) else {
            AudioServicesPlayAlertSound(Self.systemSound)
            return
        }
        playing = sound
        AudioServicesPlayAlertSoundWithCompletion(sound) {
            Task { @MainActor in InAppAlertSound.shared.finished(sound) }
        }
    }

    /// So sounds of messages that arrive together don't pile up.
    private func stop() {
        guard let playing else { return }
        self.playing = nil
        AudioServicesDisposeSystemSoundID(playing)
    }

    private func finished(_ sound: SystemSoundID) {
        // Already disposed of when another one started.
        guard playing == sound else { return }
        stop()
    }

    private static func load(_ url: URL) -> SystemSoundID? {
        var sound: SystemSoundID = 0
        return AudioServicesCreateSystemSoundID(url as CFURL, &sound) == kAudioServicesNoError ? sound : nil
    }
}
