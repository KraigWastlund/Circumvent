import SwiftUI

/// In the title bar of a live game.
struct GameSoundButton: View {
    let sounds: GameSounds

    var body: some View {
        Button(action: sounds.toggle) {
            Image(systemName: sounds.isOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                // As wide in both states, so it doesn't move.
                .frame(minWidth: 28)
        }
        .accessibilityLabel("Game sounds")
        .accessibilityValue(sounds.isOn ? "On" : "Off")
    }
}

/// The sounds of Word Bomb while its screen shows.
struct WordBombSounds: ViewModifier {
    let sounds: GameSounds
    let game: TriviaGame?
    let refusals: Int
    let now: () -> Int

    @Environment(\.scenePhase) private var scenePhase

    /// Another one starts the ticking anew.
    private struct Fuse: Equatable {
        var turn: BombTurn?
        var isSilent: Bool
    }

    /// Nil also once the game has ended.
    private var bomb: BombState? { game?.isFinished == false ? game?.bomb : nil }
    private var isSilent: Bool { scenePhase == .background }

    func body(content: Content) -> some View {
        content
            .modifier(GameSoundLife(sounds: sounds))
            .onChange(of: bomb) { old, new in
                if !isSilent { sounds.play(LiveGameSounds.ofBomb(from: old, to: new)) }
            }
            .onChange(of: refusals) { sounds.play(.reject) }
            .task(id: Fuse(turn: bomb?.current, isSilent: isSilent)) {
                guard !isSilent, let turn = bomb?.current else { return }
                await LiveGameSounds.burn(turn, now: now) { sounds.play($0) }
            }
    }
}

/// The sounds of Quick Draw while its screen shows.
struct QuickDrawSounds: ViewModifier {
    let sounds: GameSounds
    let game: TriviaGame?
    let secondsLeft: Int

    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .modifier(GameSoundLife(sounds: sounds))
            .onChange(of: game) { old, new in
                if scenePhase != .background, let sound = LiveGameSounds.ofDrawing(from: old, to: new) { sounds.play(sound) }
            }
            .onChange(of: secondsLeft) { _, seconds in
                if scenePhase != .background, let sound = LiveGameSounds.ofSeconds(seconds, in: game) { sounds.play(sound) }
            }
    }
}

private struct GameSoundLife: ViewModifier {
    let sounds: GameSounds

    func body(content: Content) -> some View {
        content
            .onAppear { sounds.prepare() }
            .onDisappear { sounds.stop() }
    }
}
