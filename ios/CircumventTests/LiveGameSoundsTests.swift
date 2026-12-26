import AVFoundation
import XCTest
@testable import Circumvent

@MainActor
private final class FakeSoundPlayer: GameSoundPlaying {
    var played: [GameSound] = []
    var prepared = 0
    var stopped = 0

    func prepare() { prepared += 1 }
    func play(_ sound: GameSound) { played.append(sound) }
    func stop() { stopped += 1 }
}

@MainActor
final class LiveGameSoundsTests: XCTestCase {
    private let turn = BombTurn(uid: "ben", combo: "er", startsAt: 0, endsAt: 10_000)
    private let boom = BombEvent.boom(uid: "ben", combo: "er")
    private var round: BombState { BombState(round: 1, turn: 4, current: turn, last: .found(uid: "ann", word: "station")) }

    private func changed(_ bomb: BombState, _ change: (inout BombState) -> Void) -> BombState {
        var bomb = bomb
        change(&bomb)
        return bomb
    }

    // MARK: Word Bomb

    func testEverythingThatHappensToTheBomb() {
        XCTAssertEqual(LiveGameSounds.ofBomb(from: changed(round) { $0.turn = 3 }, to: round), [.pass])
        XCTAssertEqual(LiveGameSounds.ofBomb(from: round, to: changed(round) { $0.turn = 5; $0.last = boom }), [.boom])
        let over = changed(round) { $0.turn = 5; $0.current = nil; $0.last = boom; $0.winner = "ann" }
        XCTAssertEqual(LiveGameSounds.ofBomb(from: round, to: over), [.boom, .win])
        XCTAssertEqual(LiveGameSounds.ofBomb(from: round, to: changed(over) { $0.winner = nil }), [.boom])
        XCTAssertEqual(LiveGameSounds.ofBomb(from: over, to: BombState(round: 2, turn: 6, current: turn)), [.roundStart])
        // Opening the game, someone coming in, and the end of the game.
        XCTAssertEqual(LiveGameSounds.ofBomb(from: nil, to: over), [])
        XCTAssertEqual(LiveGameSounds.ofBomb(from: round, to: changed(round) { $0.circle = ["cat"] }), [])
        XCTAssertEqual(LiveGameSounds.ofBomb(from: over, to: nil), [])
    }

    func testTheFuseTicksFasterAndFaster() {
        let gaps = stride(from: 0, through: 15_000, by: 500).map { LiveGameSounds.tickEvery(left: $0) }
        XCTAssertEqual(gaps, gaps.sorted())
        XCTAssertEqual(gaps.first, 110)
        XCTAssertEqual(gaps.last, 1_000)
        XCTAssertEqual(LiveGameSounds.tick(turn, left: 3_600), .tick)
        XCTAssertEqual(LiveGameSounds.tick(turn, left: 3_400), .hurryTick)
    }

    func testTicksOnlyWhileTheFuseBurns() async {
        let start = ServerClock.uptime()
        let fuse = BombTurn(uid: "ann", combo: "er", startsAt: start + 100, endsAt: start + 700)
        var heard: [(sound: GameSound, at: Int)] = []
        await LiveGameSounds.burn(fuse, now: ServerClock.uptime) { heard.append(($0, ServerClock.uptime())) }
        XCTAssertGreaterThanOrEqual(ServerClock.uptime(), fuse.endsAt)
        XCTAssertGreaterThan(heard.count, 1)
        XCTAssertEqual(heard.first?.sound, .tick)
        XCTAssertTrue(heard.allSatisfy { $0.at >= fuse.startsAt })

        heard = []
        await LiveGameSounds.burn(fuse, now: ServerClock.uptime) { heard.append(($0, 0)) }
        XCTAssertTrue(heard.isEmpty)
    }

    func testTheTickingStopsWhenTheBombMovesOn() async {
        var heard = 0
        let ticking = Task { await LiveGameSounds.burn(turn, now: { 1_000 }) { _ in heard += 1 } }
        for _ in 0..<200 where heard == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        ticking.cancel()
        await ticking.value
        XCTAssertEqual(heard, 1)
    }

    // MARK: Quick Draw

    private func game(
        _ phase: DrawLive.Phase, _ round: Int, winner: String? = nil, isFinished: Bool = false, scores: [String: Int] = [:]
    ) -> TriviaGame {
        TriviaGame(
            isFinished: isFinished, playedIds: ["ann", "ben"],
            live: DrawLive(phase: phase, round: round, scores: scores, winnerId: winner)
        )
    }

    func testEverythingThatHappensInQuickDraw() {
        let drawing = game(.drawing, 1)
        let guessed = game(.reveal, 1, winner: "ann")
        XCTAssertEqual(LiveGameSounds.ofDrawing(from: game(.waiting, 0), to: drawing), .roundStart)
        XCTAssertEqual(LiveGameSounds.ofDrawing(from: drawing, to: guessed), .correct)
        XCTAssertNil(LiveGameSounds.ofDrawing(from: drawing, to: game(.reveal, 1)))
        XCTAssertEqual(LiveGameSounds.ofDrawing(from: guessed, to: game(.drawing, 2)), .roundStart)
        XCTAssertNil(LiveGameSounds.ofDrawing(from: guessed, to: game(.waiting, 1)))
        let over = game(.waiting, 10, isFinished: true, scores: ["ann": 90])
        XCTAssertEqual(LiveGameSounds.ofDrawing(from: guessed, to: over), .win)
        XCTAssertNil(LiveGameSounds.ofDrawing(from: guessed, to: game(.waiting, 10, isFinished: true)))
        XCTAssertNil(LiveGameSounds.ofDrawing(from: over, to: over))
        XCTAssertNil(LiveGameSounds.ofDrawing(from: nil, to: drawing))
        XCTAssertNil(LiveGameSounds.ofDrawing(from: drawing, to: nil))
    }

    func testTheLastSecondsOfADrawing() {
        let heard = (0...45).filter { LiveGameSounds.ofSeconds($0, in: game(.drawing, 1)) == .tick }
        XCTAssertEqual(heard, [1, 2, 3, 4, 5])
        XCTAssertNil(LiveGameSounds.ofSeconds(3, in: game(.reveal, 1)))
        XCTAssertNil(LiveGameSounds.ofSeconds(3, in: game(.drawing, 1, isFinished: true)))
        XCTAssertNil(LiveGameSounds.ofSeconds(3, in: nil))
    }

    // MARK: The sounds

    func testEverySoundIsCleanAndAsLoudAsItShouldBe() throws {
        for sound in GameSound.allCases {
            let samples = GameTones.render(sound)
            XCTAssertEqual(Double(samples.count), sound.seconds * Double(GameTones.sampleRate), accuracy: 1, "\(sound)")
            let peak = samples.map { abs(Double($0)) }.max() ?? 0
            XCTAssertEqual(peak, sound.loudness * Double(Int16.max), accuracy: 700, "\(sound)")
            // A jump at either end would crackle.
            XCTAssertLessThan(abs(Int(samples[0])), 100, "\(sound)")
            XCTAssertLessThan(abs(Int(samples[samples.count - 1])), 100, "\(sound)")
            let player = try AVAudioPlayer(data: GameTones.file(samples), fileTypeHint: AVFileType.wav.rawValue)
            XCTAssertEqual(player.duration, sound.seconds, accuracy: 0.001, "\(sound)")
            XCTAssertEqual(player.numberOfChannels, 1)
        }
        XCTAssertEqual(GameTones.render(.boom), GameTones.render(.boom))
    }

    // MARK: The button

    private func emptyDefaults() throws -> UserDefaults {
        let name = "LiveGameSoundsTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testTheButtonTurnsThemOffAndIsRemembered() throws {
        let defaults = try emptyDefaults()
        let player = FakeSoundPlayer()
        let sounds = GameSounds(player: player, defaults: defaults)
        XCTAssertTrue(sounds.isOn)
        sounds.play(.pass)
        sounds.toggle()
        XCTAssertEqual(player.stopped, 1)
        sounds.play(.boom)
        sounds.prepare()
        XCTAssertEqual(player.prepared, 0)
        XCTAssertFalse(GameSounds(player: player, defaults: defaults).isOn)
        sounds.toggle()
        XCTAssertEqual(player.prepared, 1)
        sounds.play(.win)
        XCTAssertTrue(GameSounds(player: player, defaults: defaults).isOn)
        XCTAssertEqual(player.played, [.pass, .win])
    }

    func testTheFanfareComesAfterTheBang() async throws {
        let player = FakeSoundPlayer()
        let sounds = GameSounds(player: player, defaults: try emptyDefaults(), gap: .milliseconds(50))
        sounds.play([.boom, .win])
        XCTAssertEqual(player.played, [.boom])
        for _ in 0..<200 where player.played.count < 2 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(player.played, [.boom, .win])

        // Not when the game was closed in between.
        sounds.play([.boom, .win])
        sounds.stop()
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(player.played, [.boom, .win, .boom])
    }
}
