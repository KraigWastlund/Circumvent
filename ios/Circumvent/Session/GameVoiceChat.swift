import Foundation
import Observation
import os

/// The sound of a voice chat on this device; `WebRTCVoice` in the app.
@MainActor
protocol VoiceEngine: AnyObject {
    /// Takes over the device's audio, with the microphone still off.
    func start() async throws
    func setMicrophone(_ isOn: Bool)
    func connect(_ onEvent: @escaping @MainActor (VoicePeerEvent) -> Void) throws -> VoicePeer
    func stop()
}

enum VoicePeerEvent: Equatable, Sendable {
    case candidate(VoiceCandidate)
    case connected
    case failed
}

/// The connection to one other person.
@MainActor
protocol VoicePeer: AnyObject {
    func offer(isRestart: Bool) async throws -> String
    func answer(_ offer: String) async throws -> String
    func accept(answer: String) async throws
    func add(_ candidate: VoiceCandidate) async throws
    /// Whether the other person is heard here.
    func setAudible(_ isAudible: Bool)
    /// How loud each one is right now, from 0 to 1.
    func levels() async -> (theirs: Double, own: Double)
    func close()
}

struct VoicePermission {
    var current: () -> MicrophonePermission = { .current }
    var request: () async -> Bool = { await MicrophonePermission.request() }
}

/// The voice chat of a live game while its screen shows. The connections stay for the whole game;
/// only the microphone goes on and off, so everyone is heard the moment a round ends.
@MainActor
@Observable
final class GameVoiceChat {
    enum Phase: Equatable { case off, joining, full, on, failed }

    struct Person: Identifiable, Equatable {
        var id: String
        var isConnected: Bool
        var isMuted: Bool
        var isSpeaking = false
    }

    /// In milliseconds.
    struct Timing: Sendable {
        var staying = 15_000
        /// A connection that isn't there after this long is offered again.
        var patience = 15_000
        var check = 3_000
        var levels = 250
        var retry = 2_000
    }

    /// Both are kept on this device, for every game.
    static let onKey = "games.voice"
    static let mutedKey = "games.voice.muted"
    /// Quieter than this is the room, not a person.
    static let speakingLevel = 0.03
    /// Between two words someone still counts as speaking.
    private static let speakingPause = 700
    private static let mostEarly = 200

    private(set) var phase = Phase.off
    private(set) var isMuted: Bool
    /// Whether people can talk right now, not counting who muted themselves.
    private(set) var isOpen = false
    /// Everyone in the voice chat, this person too.
    private(set) var people: [Person] = []
    /// There is a voice chat here. Not for a game that had ended before it was opened.
    private(set) var isAvailable = false
    /// The microphone has to be allowed in Settings.
    var needsPermission = false

    @ObservationIgnored private let chatId: String
    @ObservationIgnored private let gameId: String
    @ObservationIgnored private let uid: String
    @ObservationIgnored private let server: VoiceSignaling
    @ObservationIgnored private let engine: VoiceEngine
    @ObservationIgnored private let permission: VoicePermission
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let clock: () -> Int
    @ObservationIgnored private let log = Logger(subsystem: "com.ktw.circumvent", category: "GameVoice")

    @ObservationIgnored private var isHere = false
    /// This person has the voice chat open on another device, which took over.
    @ObservationIgnored private var isElsewhere = false
    @ObservationIgnored private var isAsking = false
    /// Nil while not in the voice chat.
    @ObservationIgnored private var session: String?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var links: [String: Link] = [:]
    /// From people whose document isn't here yet.
    @ObservationIgnored private var early: [VoiceSignal] = []
    @ObservationIgnored private var present: [VoiceMember] = []
    @ObservationIgnored private var spokeAt: [String: Int] = [:]

    /// One other person, for as long as they stay.
    private final class Link {
        let uid: String
        let session: String
        let isOffering: Bool
        var peer: VoicePeer?
        /// Goes up with each new peer, so events of an old one don't count.
        var generation = 0
        var isConnected = false
        var isClosed = false
        var offeredAt = 0
        var fingerprint: String?
        /// Candidates can only be added once the other side is described.
        var isDescribed = false
        var waiting: [VoiceCandidate] = []
        /// Own ones, until the offer or answer they belong to has gone out.
        var unsent: [VoiceCandidate]? = []
        /// One step after the other.
        var work: Task<Void, Never>?

        init(uid: String, session: String, isOffering: Bool) {
            self.uid = uid
            self.session = session
            self.isOffering = isOffering
        }
    }

    init(
        chatId: String, gameId: String, uid: String, server: VoiceSignaling, engine: VoiceEngine? = nil,
        permission: VoicePermission = VoicePermission(), defaults: UserDefaults = .standard, timing: Timing = Timing(),
        clock: @escaping () -> Int = ServerClock.uptime
    ) {
        self.chatId = chatId
        self.gameId = gameId
        self.uid = uid
        self.server = server
        self.engine = engine ?? WebRTCVoice()
        self.permission = permission
        self.defaults = defaults
        self.timing = timing
        self.clock = clock
        isMuted = defaults.bool(forKey: Self.mutedKey)
    }

    // MARK: What happens around it

    /// The game's document says something new, or this person got their place in it.
    func changed(_ game: TriviaGame?, isPlaying: Bool) {
        if isPlaying, game?.isFinished == false { isAvailable = true }
        let isOpen = GameVoice.isOpen(game)
        if isOpen != self.isOpen {
            self.isOpen = isOpen
            applySound()
        }
        start()
    }

    /// The screen shows, or no longer does. `done` is called once the server knows.
    func setHere(_ here: Bool, done: @escaping @MainActor @Sendable () -> Void = {}) {
        guard isHere != here else { return done() }
        isHere = here
        if here {
            isElsewhere = false
            start()
            done()
        } else {
            stop(done: done)
        }
    }

    /// The game is gone.
    func close() {
        isAvailable = false
        stop()
    }

    // MARK: What this person does

    /// The button in the title bar: turns voice chat on, and after that the own microphone off and on.
    func tapMicrophone() async {
        switch phase {
        case .off, .failed: await turnOn()
        case .joining, .full, .on: setMuted(!isMuted)
        }
    }

    func turnOn() async {
        guard !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        switch permission.current() {
        case .granted: break
        case .denied:
            needsPermission = true
            return
        case .undetermined:
            // Their answer was just no; the game goes on without voice.
            guard await permission.request() else { return }
        }
        defaults.set(true, forKey: Self.onKey)
        isElsewhere = false
        setMuted(false)
        if phase == .failed { phase = .off }
        start()
    }

    func turnOff() {
        defaults.set(false, forKey: Self.onKey)
        stop()
    }

    private func setMuted(_ muted: Bool) {
        guard muted != isMuted else { return }
        isMuted = muted
        defaults.set(muted, forKey: Self.mutedKey)
        applySound()
        if session != nil { server.stayInVoice(chatId: chatId, gameId: gameId, uid: uid, isMuted: muted) }
        showPeople()
    }

    // MARK: Being in it

    private func start() {
        guard isHere, isAvailable, !isElsewhere, phase == .off, session == nil,
              defaults.bool(forKey: Self.onKey), permission.current() == .granted else { return }
        let session = UUID().uuidString
        self.session = session
        phase = .joining
        tasks = [Task {
            do {
                try await engine.start()
            } catch {
                guard self.session == session else { return }
                log.error("Voice chat didn't start: \(error.localizedDescription)")
                stop()
                phase = .failed
                return
            }
            guard self.session == session else { return }
            applySound()
            server.joinVoice(chatId: chatId, gameId: gameId, uid: uid, session: session, isMuted: isMuted)
            run(session)
        }]
    }

    private func run(_ session: String) {
        tasks += [
            Task { await listen { server.voiceMembers(chatId: chatId, gameId: gameId) } onChange: { membersChanged($0) } },
            Task { await listen { server.voiceSignals(chatId: chatId, gameId: gameId, to: uid) } onChange: { $0.forEach(receive) } },
            Task {
                while await pause(timing.staying) {
                    server.stayInVoice(chatId: chatId, gameId: gameId, uid: uid, isMuted: isMuted)
                }
            },
            Task { while await pause(timing.check) { links.values.forEach(offerAgain) } },
            Task { while await pause(timing.levels) { await listenForSpeakers() } },
        ]
    }

    private func stop(done: @escaping @MainActor @Sendable () -> Void = {}, isTakenOver: Bool = false) {
        phase = .off
        guard session != nil else { return done() }
        session = nil
        tasks.forEach { $0.cancel() }
        tasks = []
        links.values.forEach(end)
        links = [:]
        early = []
        present = []
        people = []
        spokeAt = [:]
        engine.stop()
        if isTakenOver { return done() }
        server.leaveVoice(chatId: chatId, gameId: gameId, uid: uid, done: done)
    }

    /// Starts again when it fails.
    private func listen<Value: Sendable>(to stream: () -> AsyncStream<Value>, onChange: (Value) -> Void) async {
        repeat {
            for await value in stream() where !Task.isCancelled { onChange(value) }
        } while await pause(timing.retry)
    }

    /// False once the voice chat has ended.
    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }

    private func applySound() {
        guard session != nil else { return }
        engine.setMicrophone(isOpen && !isMuted)
        // Someone whose app hears late that a round began can't give the word away either.
        links.values.forEach { $0.peer?.setAudible(isOpen) }
        if !isOpen {
            spokeAt = [:]
            showPeople()
        }
    }

    // MARK: Who is there

    private func membersChanged(_ members: [VoiceMember]) {
        guard let session else { return }
        guard let own = members.first(where: { $0.uid == uid }) else { return }
        guard own.session == session else {
            isElsewhere = true
            return stop(isTakenOver: true)
        }
        present = Array(GameVoice.present(members).prefix(GameVoice.maxPeople))
        let isIn = present.contains { $0.uid == uid }
        phase = isIn ? .on : .full
        if !isIn { present = [] }
        let others = present.filter { $0.uid != uid }
        for link in Array(links.values) where !others.contains(where: { $0.uid == link.uid && $0.session == link.session }) {
            end(link)
            links[link.uid] = nil
        }
        for other in others where links[other.uid] == nil {
            begin(with: other)
        }
        showPeople()
    }

    private func showPeople() {
        let now = clock()
        let shown = present.map { member in
            let isOwn = member.uid == uid
            return Person(
                id: member.uid, isConnected: isOwn || links[member.uid]?.isConnected == true,
                isMuted: isOwn ? isMuted : member.isMuted,
                isSpeaking: spokeAt[member.uid].map { now - $0 < Self.speakingPause } ?? false
            )
        }
        if shown != people { people = shown }
    }

    private func listenForSpeakers() async {
        guard isOpen else { return }
        var own = 0.0
        for link in Array(links.values) where link.isConnected {
            guard let levels = await link.peer?.levels() else { continue }
            guard isOpen, !Task.isCancelled else { return }
            if levels.theirs > Self.speakingLevel { spokeAt[link.uid] = clock() }
            own = max(own, levels.own)
        }
        if own > Self.speakingLevel, !isMuted { spokeAt[uid] = clock() }
        showPeople()
    }

    // MARK: Getting connected

    private func begin(with other: VoiceMember) {
        let link = Link(uid: other.uid, session: other.session, isOffering: GameVoice.offers(uid, to: other.uid))
        guard renew(link) else { return }
        links[link.uid] = link
        if link.isOffering { offer(link, isRestart: false) }
        let theirs = early.filter { $0.from == link.uid }
        early.removeAll { $0.from == link.uid }
        theirs.forEach(receive)
    }

    private func end(_ link: Link) {
        link.isClosed = true
        link.work?.cancel()
        link.peer?.close()
        link.peer = nil
        spokeAt[link.uid] = nil
    }

    /// Gives it a new peer.
    private func renew(_ link: Link) -> Bool {
        link.peer?.close()
        link.peer = nil
        link.generation += 1
        link.isConnected = false
        link.isDescribed = false
        link.fingerprint = nil
        link.unsent = []
        let generation = link.generation
        do {
            link.peer = try engine.connect { [weak self, weak link] event in
                guard let self, let link, !link.isClosed, link.generation == generation else { return }
                self.happened(event, to: link)
            }
        } catch {
            log.error("No connection: \(error.localizedDescription)")
            return false
        }
        link.peer?.setAudible(isOpen)
        return true
    }

    private func happened(_ event: VoicePeerEvent, to link: Link) {
        switch event {
        case .candidate(let candidate):
            if link.unsent == nil { send(.candidate(candidate), to: link) } else { link.unsent?.append(candidate) }
        case .connected:
            link.isConnected = true
            showPeople()
        case .failed:
            link.isConnected = false
            showPeople()
            offerAgain(link)
        }
    }

    private func offer(_ link: Link, isRestart: Bool) {
        link.offeredAt = clock()
        step(link) { [weak self] in
            guard let self, let peer = link.peer else { return }
            link.unsent = []
            let sdp = try await peer.offer(isRestart: isRestart)
            self.describe(.offer(sdp), to: link)
        }
    }

    private func offerAgain(_ link: Link) {
        guard link.isOffering, !link.isConnected, clock() - link.offeredAt >= timing.patience else { return }
        offer(link, isRestart: true)
    }

    private func receive(_ signal: VoiceSignal) {
        guard let session, signal.toSession == session, signal.from != uid else { return }
        guard let link = links[signal.from], link.session == signal.fromSession else {
            if early.count >= Self.mostEarly { early.removeFirst() }
            early.append(signal)
            return
        }
        switch signal.content {
        case .offer(let sdp):
            guard !link.isOffering else { return }
            step(link) { [weak self] in try await self?.answer(sdp, from: link) }
        case .answer(let sdp):
            guard link.isOffering else { return }
            step(link) { [weak self] in
                try await link.peer?.accept(answer: sdp)
                await self?.wasDescribed(link)
            }
        case .candidate(let candidate):
            step(link) {
                if link.isDescribed { try await link.peer?.add(candidate) } else { link.waiting.append(candidate) }
            }
        }
    }

    private func answer(_ offer: String, from link: Link) async throws {
        let fingerprint = GameVoice.fingerprint(of: offer)
        // Their app started over; this side does too.
        if link.fingerprint != nil, link.fingerprint != fingerprint, !renew(link) { return }
        link.fingerprint = fingerprint
        guard let peer = link.peer else { return }
        link.unsent = []
        let sdp = try await peer.answer(offer)
        describe(.answer(sdp), to: link)
        await wasDescribed(link)
    }

    /// First the description, then what belongs to it.
    private func describe(_ content: VoiceSignal.Content, to link: Link) {
        guard !link.isClosed else { return }
        send(content, to: link)
        let candidates = link.unsent ?? []
        link.unsent = nil
        candidates.forEach { send(.candidate($0), to: link) }
    }

    private func wasDescribed(_ link: Link) async {
        link.isDescribed = true
        let waiting = link.waiting
        link.waiting = []
        // One that doesn't work doesn't matter: there are others.
        for candidate in waiting { try? await link.peer?.add(candidate) }
    }

    private func step(_ link: Link, _ work: @escaping @MainActor () async throws -> Void) {
        let before = link.work
        link.work = Task { [log] in
            await before?.value
            guard !link.isClosed else { return }
            do { try await work() } catch { log.error("Connecting: \(error.localizedDescription)") }
        }
    }

    private func send(_ content: VoiceSignal.Content, to link: Link) {
        guard let session, !link.isClosed else { return }
        server.sendVoiceSignal(chatId: chatId, gameId: gameId, signal: VoiceSignal(
            from: uid, to: link.uid, fromSession: session, toSession: link.session, content: content
        ))
    }
}
