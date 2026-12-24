import AVFoundation
import Observation

/// Plays an alert sound once, in the app. Heard with the silent switch on too, because the
/// person asked for it.
@MainActor
@Observable
final class AlertSoundPreview: NSObject, AVAudioPlayerDelegate {
    /// The file being played.
    private(set) var playingURL: URL?
    var isPlaying: Bool { playingURL != nil }
    @ObservationIgnored private var player: AVAudioPlayer?

    func play(_ url: URL) {
        stop()
        VoicePlayer.shared.stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: .duckOthers)
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            guard player.play() else { return VoiceAudioSession.deactivate() }
            self.player = player
            playingURL = url
        } catch {
            VoiceAudioSession.deactivate()
        }
    }

    func stop() {
        guard let player else { return }
        player.delegate = nil
        player.stop()
        finish()
    }

    private func finish() {
        player = nil
        playingURL = nil
        VoiceAudioSession.deactivate()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(finished)
        Task { @MainActor in
            guard let player, ObjectIdentifier(player) == id else { return }
            finish()
        }
    }
}
