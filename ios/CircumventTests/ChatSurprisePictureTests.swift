import SwiftUI
import Vision
import XCTest
@testable import Circumvent

/// Draws a placeholder chat with surprise lines in it, with the rows the thread uses, and keeps the
/// pictures with the test results. The chat screen itself needs someone signed in.
@MainActor
final class ChatSurprisePictureTests: XCTestCase {
    private var window: UIWindow?
    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    /// Tuesday, January 12, 2027, 2 PM Mountain time.
    private let sent: Int64 = 1_799_787_600
    private var start: ChatSurprise.Start { ChatSurprise.Start(messageId: "start", sentAt: sent) }
    private var allLines: [ChatSurprise.Line] { ChatSurprise.lines(for: start, memberIds: PreviewChat.memberIds) }

    override func setUp() async throws {
        UIView.setAnimationsEnabled(false)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        UIView.setAnimationsEnabled(true)
    }

    // MARK: Pictures

    func testDay1() async throws {
        for style in ThreadStyle.allCases {
            try await keepPart("day1", lines: 0..<3, style: style)
        }
    }

    func testDay3() async throws {
        for style in ThreadStyle.allCases {
            try await keepPart("day3", lines: 8..<16, style: style)
        }
        try await keepPart("day3-dark", lines: 8..<16, style: .bubbles, isDark: true)
    }

    func testEnding() async throws {
        for style in ThreadStyle.allCases {
            try await keepPart("ending", lines: 15..<18, style: style)
        }
        try await keepPart("ending-largeText", lines: 16..<18, style: .bubbles, hasLargeText: true)
    }

    /// Shows the part of the chat around these lines, just after the last of them came.
    private func keepPart(
        _ name: String, lines: Range<Int>, style: ThreadStyle, isDark: Bool = false, hasLargeText: Bool = false
    ) async throws {
        let preview = PreviewChat(style: style)
        let now = allLines[lines.upperBound - 1].time + 240
        fillChat(preview.chat, until: now)
        preview.load()
        preview.tick(now)
        try show(preview, isDark: isDark, hasLargeText: hasLargeText)
        await preview.scrollToEnd()
        let title = name.contains("-") ? name : "\(name)-\(style.rawValue)"
        // Bigger rows leave no room for the earlier lines.
        let last = hasLargeText ? lines.suffix(1) : lines.suffix(2)
        try keep(title, expecting: last.map { allLines[$0] })
    }

    func testALineAppearsByItself() async throws {
        let preview = PreviewChat(style: .bubbles)
        let line = allLines[1]
        fillChat(preview.chat, until: line.time)
        preview.load()
        preview.tick(line.time - 1)
        try show(preview)
        await preview.scrollToEnd()
        try keep("appears-before", expecting: [allLines[0]], missing: [line])
        preview.tick(line.time)
        await preview.scrollToEnd()
        try keep("appears-after", expecting: [allLines[0], line])
    }

    // MARK: Older messages

    func testOlderMessagesBringTheLinesAmongThem() async throws {
        let preview = PreviewChat(style: .bubbles)
        fillChat(preview.chat, until: allLines[15].time + 60, every: 25 * 60)
        preview.load()
        preview.tick(allLines[15].time + 60)
        // More than the newest page came after the sentence.
        XCTAssertEqual(preview.messages.count, 50)
        let loaded = preview.messages[0]
        XCTAssertGreaterThan(loaded.createdAt.timeIntervalSince1970, Double(allLines[7].time))
        try show(preview)
        await preview.scroll(to: loaded.id, anchor: .top)
        let places = preview.places
        XCTAssertFalse(places.values.joined().contains { $0.id == allLines[7].id })
        XCTAssertFalse(places.isEmpty)
        try keep("older-before", expecting: [])

        while preview.hasOlder { preview.pager.loadOlder() }
        XCTAssertEqual(preview.messages.count, preview.chat.messages.count)
        XCTAssertEqual(preview.places.values.joined().count, 16)
        for (id, lines) in places { XCTAssertEqual(preview.places[id], lines) }
        let host = try XCTUnwrap(preview.places.first { $0.value.contains(allLines[7]) }?.key)
        await preview.scroll(to: host, anchor: .center)
        try keep("older-after", expecting: [allLines[7]])
    }

    func testScrollingToAMessageLandsOnItsRow() async throws {
        for style in [ThreadStyle.bubbles, .notes] {
            let preview = PreviewChat(style: style)
            fillChat(preview.chat, until: allLines[17].time + 60, every: 25 * 60)
            preview.load()
            while preview.hasOlder { preview.pager.loadOlder() }
            preview.tick(allLines[17].time + 60)
            try show(preview)
            await preview.scrollToEnd()
            let ids = preview.messages.map(\.id)
            let hosts = ids.filter { preview.places[$0] != nil }
            XCTAssertGreaterThan(hosts.count, 10)
            // A message with lines under it, the one right after it, and one with none around it.
            for id in [hosts[5], ids[ids.firstIndex(of: hosts[5])! + 1], ids[20], hosts[12], hosts[1]] {
                await preview.scroll(to: id, anchor: .center)
                let frame = try XCTUnwrap(preview.frames[id], id)
                XCTAssertEqual(frame.midY, preview.viewportHeight / 2, accuracy: 2, "\(style) \(id)")
            }
        }
    }

    // MARK: - Placeholder chat

    /// Ordinary messages around the sentence: one before most of the lines, or one every so many seconds.
    private func fillChat(_ chat: FakeSurpriseChat, until end: Int64, every seconds: Int64? = nil) {
        let texts = [
            "Did anyone feed the cat?", "Yes, this morning", "Dinner is at 6", "I can bring dessert",
            "Who has the big blue bowl? I need it on Saturday", "It's at my house", "Thanks!", "See you there",
        ]
        chat.add("before", at: sent - 1500, "Good afternoon, everyone", from: "ben")
        chat.add("start", at: sent, FakeSurpriseChat.sentence, from: "ann")
        var times: [Int64] = [sent + 60, sent + 95]
        if let seconds {
            times += stride(from: sent + seconds, to: end, by: Int(seconds))
        } else {
            for (number, line) in allLines.enumerated() where ![9, 13, 17].contains(number) { times.append(line.time - 200) }
        }
        for (number, time) in times.enumerated() where time < end {
            chat.add("m\(number)", at: time, texts[number % texts.count], from: PreviewChat.memberIds[(number * 2 + 1) % 3])
        }
    }

    // MARK: - Drawing

    private func show(_ preview: PreviewChat, isDark: Bool = false, hasLargeText: Bool = false) throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = isDark ? .dark : .light
        window.traitOverrides.preferredContentSizeCategory = hasLargeText ? .accessibilityExtraLarge : .large
        window.rootViewController = UIHostingController(rootView: PreviewThread(preview: preview))
        window.makeKeyAndVisible()
    }

    private func keep(_ name: String, expecting: [ChatSurprise.Line], missing: [ChatSurprise.Line] = []) throws {
        let window = try XCTUnwrap(window)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "surprise-\(name)-\(device)"
        attachment.lifetime = .keepAlways
        add(attachment)
        let words = try readWords(in: image)
        XCTAssertGreaterThan(words.count, 10, name)
        for line in expecting { XCTAssertTrue(contains(line, in: words), "\(name): \(text(of: line)) in \(words)") }
        for line in missing { XCTAssertFalse(contains(line, in: words), "\(name): \(text(of: line))") }
    }

    private func text(of line: ChatSurprise.Line) -> String { line.text(names: PreviewChat.names) }

    private func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter } }

    /// Allows for one letter in eight being read wrong, because the lines are small.
    private func contains(_ line: ChatSurprise.Line, in words: String) -> Bool {
        let wanted = Array(plain(text(of: line)))
        // How many letters differ from the start of `wanted`, for the best match that ends here.
        var differences = Array(0...wanted.count)
        for letter in words {
            var diagonal = differences[0]
            for index in wanted.indices {
                let best = min(diagonal + (letter == wanted[index] ? 0 : 1), differences[index] + 1, differences[index + 1] + 1)
                diagonal = differences[index + 1]
                differences[index + 1] = best
            }
            if differences[wanted.count] <= wanted.count / 8 { return true }
        }
        return false
    }

    /// The letters in the picture, without spaces, because lines can wrap.
    private func readWords(in image: UIImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: XCTUnwrap(image.cgImage)).perform([request])
        return plain((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined())
    }
}

/// A chat with the real watch and pager, over the fake one.
@MainActor
@Observable
private final class PreviewChat {
    static let names = ["ann": "Ann", "ben": "Ben", "cat": "Cat"]
    static let memberIds = ["ann", "ben", "cat"]

    let style: ThreadStyle
    let chat = FakeSurpriseChat()
    let pager: MessagePager
    let watch = ChatSurpriseWatch(sentenceHash: FakeSurpriseChat.sentenceHash)
    private(set) var messages: [Message] = []
    private(set) var hasOlder = false
    private(set) var now = Date()
    private(set) var target: (id: String, anchor: UnitPoint)?
    @ObservationIgnored var segments = ThreadSegments()
    /// The rows on screen, relative to the top of the visible area.
    @ObservationIgnored var frames: [String: CGRect] = [:]
    @ObservationIgnored var viewportHeight: CGFloat = 0

    init(style: ThreadStyle) {
        self.style = style
        pager = MessagePager(listen: chat.listen)
    }

    var places: [String: [ChatSurprise.Line]] { ChatSurprise.places(of: watch.lines, in: messages) }

    func load() {
        pager.start { messages, hasOlder in
            self.messages = messages
            self.hasOlder = hasOlder
        }
    }

    func tick(_ time: Int64) {
        now = Date(timeIntervalSince1970: Double(time))
        watch.start(isTestBuild: true, now: now, listen: chat.listen)
        watch.tick(now: now, memberIds: Self.memberIds)
    }

    func scroll(to id: String, anchor: UnitPoint) async {
        // Again once the rows on the way are laid out.
        for _ in 0..<5 {
            target = (id, anchor)
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    func scrollToEnd() async {
        await scroll(to: messages.last!.id, anchor: .bottom)
    }
}

/// Put together like the thread: one lazy stack of segments, with the rows it uses.
private struct PreviewThread: View {
    let preview: PreviewChat

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: preview.style.rowSpacing) {
                        let messages = preview.messages
                        let places = preview.places
                        let dayStarts = ThreadDays.startIds(ChatSurprise.dayRows(messages, places: places))
                        let runStarts = ThreadGrouping.runStartIds(messages)
                        let senderChanges = ThreadGrouping.senderChangeIds(messages).subtracting(dayStarts)
                        ForEach(preview.segments.update(messages)) { segment in
                            VStack(alignment: .leading, spacing: preview.style.rowSpacing) {
                                ForEach(segment.messages) { message in
                                    ThreadRow(
                                        day: dayStarts.contains(message.id) ? message.createdAt : nil,
                                        isFirstUnread: false, lines: places[message.id] ?? [], dayStarts: dayStarts,
                                        names: PreviewChat.names, now: preview.now, spacing: preview.style.rowSpacing
                                    ) {
                                        row(message, startsRun: runStarts.contains(message.id))
                                    }
                                    .padding(.top, senderChanges.contains(message.id) ? preview.style.senderChangeSpacing : 0)
                                    .id(message.id)
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("preview")) } action: {
                                        preview.frames[message.id] = $0
                                    }
                                    .onDisappear { preview.frames[message.id] = nil }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .coordinateSpace(name: "preview")
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { preview.viewportHeight = $0 }
                .onChange(of: preview.target?.id, initial: true) { _, _ in scroll(proxy) }
                .onReceive(Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()) { _ in scroll(proxy) }
            }
            .appScreenBackground()
            .navigationTitle("Placeholder chat")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let target = preview.target else { return }
        // Until a message is laid out the list only knows its segment.
        if preview.frames[target.id] == nil, let segmentId = preview.segments.segmentId(of: target.id) {
            proxy.scrollTo(segmentId, anchor: target.anchor)
        } else {
            proxy.scrollTo(target.id, anchor: target.anchor)
        }
    }

    @ViewBuilder
    private func row(_ message: Message, startsRun: Bool) -> some View {
        let name = PreviewChat.names[message.senderId]!
        let color = AvatarPalette.colors[["ann": 0, "ben": 3, "cat": 5][message.senderId]!]
        let avatar = MessageSenderAvatar(name: name, colorHex: color, photoURL: nil)
        let isOutgoing = message.senderId == "ann"
        if preview.style == .bubbles {
            MessageBubbleView(
                message: message, isOutgoing: isOutgoing, senderName: name, showSenderName: !isOutgoing,
                now: preview.now, senderAvatar: isOutgoing ? nil : avatar, bubbleColorHex: color
            )
        } else {
            StyledMessageRow(
                style: preview.style, message: message, senderName: name, senderAvatar: avatar,
                startsRun: startsRun, now: preview.now
            )
        }
    }
}
