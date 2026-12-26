import XCTest
@testable import Circumvent

/// Firestore for a voice chat, for everyone in it.
private final class FakeVoiceServer: VoiceSignaling, @unchecked Sendable {
    var members: [VoiceMember] = []
    var sent: [VoiceSignal] = []
    private var time = 1_000
    private var memberStreams: [AsyncStream<[VoiceMember]>.Continuation] = []
    private var signalStreams: [String: AsyncStream<[VoiceSignal]>.Continuation] = [:]

    func publish() { memberStreams.forEach { $0.yield(members) } }

    func add(_ uid: String, session: String) {
        time += 1
        members.removeAll { $0.uid == uid }
        members.append(VoiceMember(uid: uid, session: session, joinedAt: time, at: time))
        publish()
    }

    func remove(_ uid: String) {
        members.removeAll { $0.uid == uid }
        publish()
    }

    func deliver(_ signal: VoiceSignal) { signalStreams[signal.to]?.yield([signal]) }

    func voiceMembers(chatId: String, gameId: String) -> AsyncStream<[VoiceMember]> {
        AsyncStream { memberStreams.append($0); $0.yield(members) }
    }

    func voiceSignals(chatId: String, gameId: String, to uid: String) -> AsyncStream<[VoiceSignal]> {
        AsyncStream { continuation in
            signalStreams[uid] = continuation
            let waiting = sent.filter { $0.to == uid }
            if !waiting.isEmpty { continuation.yield(waiting) }
        }
    }

    func joinVoice(chatId: String, gameId: String, uid: String, session: String, isMuted: Bool) {
        add(uid, session: session)
    }

    func stayInVoice(chatId: String, gameId: String, uid: String, isMuted: Bool) {
        guard let index = members.firstIndex(where: { $0.uid == uid }) else { return }
        members[index].isMuted = isMuted
        publish()
    }

    func leaveVoice(chatId: String, gameId: String, uid: String, done: @escaping @MainActor @Sendable () -> Void) {
        remove(uid)
        MainActor.assumeIsolated { done() }
    }

    func sendVoiceSignal(chatId: String, gameId: String, signal: VoiceSignal) {
        sent.append(signal)
        deliver(signal)
    }
}

/// Connected once both sides are described and it has a candidate of the other side.
@MainActor
private final class FakePeer: VoicePeer {
    let name: String
    let onEvent: @MainActor (VoicePeerEvent) -> Void
    var log: [String] = []
    var isAudible = false
    var isClosed = false
    var level = 0.0

    init(name: String, onEvent: @escaping @MainActor (VoicePeerEvent) -> Void) {
        self.name = name
        self.onEvent = onEvent
    }

    private func found() { onEvent(.candidate(VoiceCandidate(candidate: "of \(name)", sdpMid: "0", sdpMLineIndex: 0))) }

    func offer(isRestart: Bool) async throws -> String {
        log.append(isRestart ? "restart" : "offer")
        found()
        return "a=fingerprint:\(name)"
    }

    func answer(_ offer: String) async throws -> String {
        log.append("answer")
        found()
        return "a=fingerprint:\(name)"
    }

    func accept(answer: String) async throws { log.append("accept") }

    func add(_ candidate: VoiceCandidate) async throws {
        log.append(candidate.candidate)
        onEvent(.connected)
    }

    func setAudible(_ isAudible: Bool) { self.isAudible = isAudible }
    func levels() async -> (theirs: Double, own: Double) { (level, 0) }
    func close() { isClosed = true }
}

@MainActor
private final class FakeEngine: VoiceEngine {
    struct Broken: Error {}

    let name: String
    var isBroken = false
    var isRunning = false
    var isMicrophoneOn = false
    var peers: [FakePeer] = []

    init(name: String) { self.name = name }

    func start() async throws {
        if isBroken { throw Broken() }
        isRunning = true
    }

    func setMicrophone(_ isOn: Bool) { isMicrophoneOn = isOn }

    func connect(_ onEvent: @escaping @MainActor (VoicePeerEvent) -> Void) throws -> VoicePeer {
        let peer = FakePeer(name: "\(name)\(peers.count + 1)", onEvent: onEvent)
        peers.append(peer)
        return peer
    }

    func stop() {
        isRunning = false
        isMicrophoneOn = false
    }
}

@MainActor
final class GameVoiceTests: XCTestCase {
    private struct Player {
        var chat: GameVoiceChat
        var engine: FakeEngine
        var defaults: UserDefaults
    }

    private let server = FakeVoiceServer()
    private var time = 0
    private var players: [Player] = []

    private let lobby = TriviaGame(live: DrawLive())
    private let drawing = TriviaGame(live: DrawLive(phase: .drawing, round: 1, drawerId: "ann"))
    private let reveal = TriviaGame(live: DrawLive(phase: .reveal, round: 1, drawerId: "ann"))
    private var over: TriviaGame {
        var game = TriviaGame(live: DrawLive(round: 10))
        game.isFinished = true
        return game
    }

    override func tearDown() async throws {
        players.forEach { $0.chat.setHere(false) }
        players = []
    }

    /// With voice chat turned on earlier, unless it says otherwise.
    private func player(
        _ uid: String, isOn: Bool = true, permission: MicrophonePermission = .granted, says: Bool = true
    ) -> Player {
        let suite = "GameVoiceTests.\(uid).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(isOn, forKey: GameVoiceChat.onKey)
        let engine = FakeEngine(name: uid)
        var allowed = permission
        let chat = GameVoiceChat(
            chatId: "chat", gameId: "game", uid: uid, server: server, engine: engine,
            permission: VoicePermission(current: { allowed }, request: {
                allowed = says ? .granted : .denied
                return says
            }),
            defaults: defaults, timing: .init(staying: 60_000, patience: 1_000, check: 10, levels: 10, retry: 10),
            clock: { [unowned self] in time }
        )
        let player = Player(chat: chat, engine: engine, defaults: defaults)
        players.append(player)
        return player
    }

    private func open(_ player: Player, _ game: TriviaGame? = nil) {
        player.chat.setHere(true)
        player.chat.changed(game ?? lobby, isPlaying: true)
    }

    private func wait(_ what: String, line: UInt = #line, until isTrue: () -> Bool) async {
        for _ in 0..<400 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isTrue(), what, line: line)
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(60)) }

    private func isConnected(_ player: Player, to uid: String) -> Bool {
        player.chat.people.first { $0.id == uid }?.isConnected == true
    }

    // MARK: Rules

    func testWhoIsThere() {
        func member(_ uid: String, joined: Int?, at: Int?) -> VoiceMember {
            VoiceMember(uid: uid, session: uid, joinedAt: joined, at: at)
        }
        let present = GameVoice.present([
            member("new", joined: nil, at: nil), member("b", joined: 10, at: 100_000), member("gone", joined: 1, at: 39_999),
            member("a", joined: 10, at: 40_000), member("first", joined: 5, at: 90_000),
        ])
        XCTAssertEqual(present.map(\.uid), ["first", "a", "b", "new"])
    }

    func testTheSmallerUidOffers() {
        XCTAssertTrue(GameVoice.offers("Zed", to: "ann"))
        XCTAssertFalse(GameVoice.offers("ann", to: "Zed"))
        XCTAssertTrue(GameVoice.offers("ann", to: "anna"))
    }

    func testPeopleCanTalkExceptWhileSomeoneDraws() {
        XCTAssertTrue(GameVoice.isOpen(lobby))
        XCTAssertFalse(GameVoice.isOpen(drawing))
        XCTAssertTrue(GameVoice.isOpen(reveal))
        XCTAssertTrue(GameVoice.isOpen(over))
        XCTAssertFalse(GameVoice.isOpen(nil))
    }

    func testSignalsSurviveFirestore() {
        for content in [
            VoiceSignal.Content.offer("o"), .answer("a"),
            .candidate(VoiceCandidate(candidate: "c", sdpMid: "0", sdpMLineIndex: 0)),
        ] {
            let signal = VoiceSignal(from: "ann", to: "ben", fromSession: "1", toSession: "2", content: content)
            XCTAssertEqual(VoiceSignal(data: signal.data), signal)
        }
        XCTAssertNil(VoiceSignal(data: ["from": "ann", "to": "ben", "fromSession": "1", "toSession": "2", "kind": "offer"]))
    }

    /// The examples Android and the rules are tested against too.
    func testWhatTheAppsExchange() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let contract = try XCTUnwrap(all["quickDraw"] as? [String: Any])

        var voice = try XCTUnwrap(contract["voice"] as? [String: Any])
        voice["joinedAt"] = Date(timeIntervalSince1970: 1)
        voice["at"] = Date(timeIntervalSince1970: 16)
        XCTAssertEqual(VoiceMember(uid: "ann", data: voice), VoiceMember(
            uid: "ann", session: "5f0c8a52-6f0e-4a63-9d53-0c8f6c1f7b11", joinedAt: 1_000, at: 16_000
        ))

        let signals = try XCTUnwrap(contract["voiceSignals"] as? [String: [String: Any]])
        XCTAssertEqual(signals.count, 3)
        for (kind, example) in signals {
            let signal = try XCTUnwrap(VoiceSignal(data: example), kind)
            var sent = example
            sent["createdAt"] = nil
            XCTAssertEqual(signal.data as NSDictionary, sent as NSDictionary)
        }
    }

    func testStatus() {
        XCTAssertNil(GameVoiceText.status(.off, isOpen: true, isMuted: false))
        XCTAssertEqual(GameVoiceText.status(.on, isOpen: true, isMuted: false), "Mics open")
        XCTAssertEqual(GameVoiceText.status(.on, isOpen: true, isMuted: true), "You're muted")
        XCTAssertEqual(GameVoiceText.status(.on, isOpen: false, isMuted: false), "Mics muted during drawing")
        XCTAssertEqual(GameVoiceText.status(.full, isOpen: true, isMuted: false), "Voice is full")
    }

    // MARK: Getting connected

    func testTwoPeopleConnect() async {
        let ann = player("ann"), ben = player("ben")
        open(ann)
        open(ben)
        await wait("connected") { isConnected(ann, to: "ben") && isConnected(ben, to: "ann") }
        XCTAssertEqual(ann.engine.peers.map(\.log), [["offer", "accept", "of ben1"]])
        XCTAssertEqual(ben.engine.peers.map(\.log), [["answer", "of ann1"]])
        // The description goes first, though the candidate was there before it.
        XCTAssertEqual(server.sent.first { $0.from == "ann" }?.content, .offer("a=fingerprint:ann1"))
        XCTAssertEqual(server.sent.first { $0.from == "ben" }?.content, .answer("a=fingerprint:ben1"))
        XCTAssertTrue(ann.engine.isMicrophoneOn)
        XCTAssertTrue(ann.engine.peers[0].isAudible)
    }

    func testWhatComesBeforeThePersonWaits() async {
        let ben = player("ben")
        open(ben)
        await wait("in") { ben.chat.phase == .on }
        let own = server.members[0].session
        func signal(_ content: VoiceSignal.Content, to session: String) -> VoiceSignal {
            VoiceSignal(from: "ann", to: "ben", fromSession: "s1", toSession: session, content: content)
        }
        server.deliver(signal(.offer("old"), to: "an earlier one"))
        server.deliver(signal(.candidate(VoiceCandidate(candidate: "early", sdpMid: "0", sdpMLineIndex: 0)), to: own))
        server.deliver(signal(.offer("a=fingerprint:x"), to: own))
        await settle()
        XCTAssertTrue(ben.engine.peers.isEmpty)
        server.add("ann", session: "s1")
        await wait("answered") { ben.engine.peers.first?.log == ["answer", "early"] }
    }

    func testOffersAgainUntilItWorks() async {
        let ann = player("ann")
        open(ann)
        await wait("in") { ann.chat.phase == .on }
        server.add("ben", session: "s1")
        await wait("offered") { ann.engine.peers.first?.log == ["offer"] }
        await settle()
        XCTAssertEqual(ann.engine.peers[0].log, ["offer"])
        time = 1_000
        await wait("again") { ann.engine.peers[0].log == ["offer", "restart"] }
        ann.engine.peers[0].onEvent(.connected)
        time = 5_000
        await settle()
        XCTAssertEqual(ann.engine.peers[0].log.count, 2)
        ann.engine.peers[0].onEvent(.failed)
        await wait("after a failure") { ann.engine.peers[0].log.count == 3 }
    }

    func testSomeoneWhoComesBackGetsANewConnection() async {
        let ann = player("ann")
        open(ann)
        await wait("in") { ann.chat.phase == .on }
        server.add("ben", session: "s1")
        await wait("first") { ann.engine.peers.count == 1 }
        server.add("ben", session: "s2")
        await wait("second") { ann.engine.peers.count == 2 }
        XCTAssertTrue(ann.engine.peers[0].isClosed)
        server.remove("ben")
        await wait("gone") { ann.engine.peers[1].isClosed }
        XCTAssertEqual(ann.chat.people.map(\.id), ["ann"])
    }

    func testANewFingerprintGetsANewPeer() async {
        let ben = player("ben")
        open(ben)
        await wait("in") { ben.chat.phase == .on }
        server.add("ann", session: "s1")
        func offer(_ print: String) {
            server.deliver(VoiceSignal(
                from: "ann", to: "ben", fromSession: "s1", toSession: server.members.first { $0.uid == "ben" }!.session,
                content: .offer("a=fingerprint:\(print)")
            ))
        }
        offer("x")
        offer("x")
        await wait("same") { ben.engine.peers.first?.log == ["answer", "answer"] }
        offer("y")
        await wait("other") { ben.engine.peers.count == 2 && ben.engine.peers[1].log == ["answer"] }
        XCTAssertTrue(ben.engine.peers[0].isClosed)
    }

    func testOnlySixPeople() async {
        for number in 1...6 { server.add("p\(number)", session: "s\(number)") }
        let ann = player("ann")
        open(ann)
        await wait("full") { ann.chat.phase == .full }
        XCTAssertTrue(ann.engine.peers.isEmpty)
        server.remove("p3")
        await wait("a place") { ann.chat.phase == .on }
        XCTAssertEqual(ann.engine.peers.count, 5)
    }

    // MARK: The microphone

    func testTheMicrophoneFollowsTheGame() async {
        let ann = player("ann")
        open(ann)
        await wait("in") { ann.chat.phase == .on }
        server.add("ben", session: "s1")
        await wait("ben") { ann.engine.peers.count == 1 }
        for (game, isOpen) in [(drawing, false), (reveal, true), (drawing, false), (over, true)] {
            ann.chat.changed(game, isPlaying: !game.isFinished)
            XCTAssertEqual(ann.engine.isMicrophoneOn, isOpen)
            XCTAssertEqual(ann.engine.peers[0].isAudible, isOpen)
        }
        // The same connection the whole time.
        XCTAssertEqual(ann.engine.peers.count, 1)
        XCTAssertFalse(ann.engine.peers[0].isClosed)
    }

    func testMutingYourselfStays() async {
        let ann = player("ann")
        open(ann, drawing)
        await wait("in") { ann.chat.phase == .on }
        await ann.chat.tapMicrophone()
        XCTAssertTrue(ann.chat.isMuted)
        XCTAssertEqual(server.members.first?.isMuted, true)
        ann.chat.changed(reveal, isPlaying: true)
        XCTAssertFalse(ann.engine.isMicrophoneOn)
        XCTAssertTrue(ann.defaults.bool(forKey: GameVoiceChat.mutedKey))
        await ann.chat.tapMicrophone()
        XCTAssertTrue(ann.engine.isMicrophoneOn)
    }

    func testShowsWhoSpeaks() async {
        let ann = player("ann")
        open(ann)
        await wait("in") { ann.chat.phase == .on }
        server.add("ben", session: "s1")
        await wait("ben") { ann.engine.peers.count == 1 }
        ann.engine.peers[0].onEvent(.connected)
        ann.engine.peers[0].level = 0.2
        await wait("speaks") { ann.chat.people.last?.isSpeaking == true }
        ann.engine.peers[0].level = 0
        await settle()
        time += 2_000
        await wait("quiet") { ann.chat.people.last?.isSpeaking == false }
    }

    // MARK: On and off

    func testNothingHappensUntilItIsTurnedOn() async {
        let ann = player("ann", isOn: false, permission: .undetermined)
        open(ann)
        await settle()
        XCTAssertEqual(ann.chat.phase, .off)
        XCTAssertFalse(ann.engine.isRunning)
        await ann.chat.tapMicrophone()
        await wait("in") { ann.chat.phase == .on }
        XCTAssertTrue(ann.defaults.bool(forKey: GameVoiceChat.onKey))
        ann.chat.turnOff()
        XCTAssertFalse(ann.engine.isRunning)
        XCTAssertTrue(server.members.isEmpty)
        ann.chat.changed(reveal, isPlaying: true)
        XCTAssertEqual(ann.chat.phase, .off)
    }

    func testWithoutPermissionTheGameGoesOnWithoutVoice() async {
        let ann = player("ann", isOn: false, permission: .undetermined, says: false)
        open(ann)
        await ann.chat.turnOn()
        XCTAssertEqual(ann.chat.phase, .off)
        XCTAssertFalse(ann.chat.needsPermission)
        // Only Settings can change it now.
        await ann.chat.turnOn()
        XCTAssertTrue(ann.chat.needsPermission)
        XCTAssertFalse(ann.engine.isRunning)
    }

    func testAGameThatWasOverHasNoVoiceChat() async {
        let ann = player("ann")
        ann.chat.setHere(true)
        ann.chat.changed(over, isPlaying: false)
        await settle()
        XCTAssertFalse(ann.chat.isAvailable)
        XCTAssertFalse(ann.engine.isRunning)
    }

    func testLeavesWithTheScreenAndComesBack() async {
        let ann = player("ann")
        open(ann)
        await wait("in") { ann.chat.phase == .on }
        let first = server.members[0].session
        var isDone = false
        ann.chat.setHere(false) { isDone = true }
        XCTAssertTrue(isDone)
        XCTAssertTrue(server.members.isEmpty)
        XCTAssertFalse(ann.engine.isRunning)
        ann.chat.setHere(true)
        await wait("back") { ann.chat.phase == .on }
        XCTAssertNotEqual(server.members[0].session, first)
    }

    func testAnotherDeviceTakesOver() async {
        let ann = player("ann")
        open(ann)
        await wait("in") { ann.chat.phase == .on }
        server.add("ann", session: "tablet")
        await wait("out") { ann.chat.phase == .off }
        XCTAssertEqual(server.members.map(\.session), ["tablet"])
        ann.chat.changed(reveal, isPlaying: true)
        XCTAssertEqual(ann.chat.phase, .off)
    }

    func testSaysWhenTheSoundDoesNotWork() async {
        let ann = player("ann")
        ann.engine.isBroken = true
        open(ann)
        await wait("failed") { ann.chat.phase == .failed }
        XCTAssertTrue(server.members.isEmpty)
        ann.engine.isBroken = false
        await ann.chat.tapMicrophone()
        await wait("in") { ann.chat.phase == .on }
    }
}

/// The real thing, without a network or a microphone.
@MainActor
final class WebRTCVoiceTests: XCTestCase {
    func testOffersOneAudioLineInBothDirections() async throws {
        let ann = try WebRTCVoice.testPeer(), ben = try WebRTCVoice.testPeer()
        defer { ann.close(); ben.close() }
        let offer = try await ann.offer(isRestart: false)
        XCTAssertNotNil(GameVoice.fingerprint(of: offer))
        let answer = try await ben.answer(offer)
        try await ann.accept(answer: answer)
        for sdp in [offer, answer] {
            XCTAssertEqual(sdp.components(separatedBy: "\r\nm=").count, 2)
            XCTAssertTrue(sdp.contains("\r\nm=audio"))
            XCTAssertTrue(sdp.contains("a=sendrecv"))
            XCTAssertLessThan(sdp.count, 20_000)
        }
        let again = try await ann.offer(isRestart: true)
        XCTAssertEqual(GameVoice.fingerprint(of: again), GameVoice.fingerprint(of: offer))
        _ = try await ben.answer(again)
        _ = await ann.levels()
    }

    /// Within this device, with what they'd send each other through Firestore.
    func testTwoPeersConnect() async throws {
        let both = expectation(description: "connected")
        both.expectedFulfillmentCount = 2
        both.assertForOverFulfill = false
        var found: [[VoiceCandidate]] = [[], []]
        func listener(_ index: Int) -> @MainActor (VoicePeerEvent) -> Void {
            { event in
                switch event {
                case .candidate(let candidate): found[index].append(candidate)
                case .connected: both.fulfill()
                case .failed: XCTFail("failed")
                }
            }
        }
        let ann = try WebRTCVoice.testPeer(listener(0)), ben = try WebRTCVoice.testPeer(listener(1))
        defer { ann.close(); ben.close() }
        try await ann.accept(answer: ben.answer(ann.offer(isRestart: false)))
        for _ in 0..<100 where found.contains(where: \.isEmpty) { try await Task.sleep(for: .milliseconds(50)) }
        for candidate in found[0] { try await ben.add(candidate) }
        for candidate in found[1] { try await ann.add(candidate) }
        await fulfillment(of: [both], timeout: 20)
    }
}
