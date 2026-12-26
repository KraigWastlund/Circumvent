import SwiftUI

/// Reads the per user, per chat styles build 5 saved on this device, from before styles
/// were shared. Nothing is written here anymore; the shared style wins once a chat has one.
enum ThreadStyleStore {
    static func key(chatId: String, uid: String?) -> String {
        "threadStyle.\(uid ?? "signed-out").\(chatId)"
    }

    static func load(chatId: String, uid: String?, defaults: UserDefaults = .standard) -> ThreadStyle? {
        defaults.string(forKey: key(chatId: chatId, uid: uid)).flatMap(ThreadStyle.init(rawValue:))
    }
}

enum ThreadGrouping {
    /// A new sender run starts after this much silence even from the same person.
    static let maxGap: TimeInterval = 5 * 60

    /// Ids of messages that start a run (and so show the sender header in Left Aligned):
    /// a different sender, a gap over `maxGap`, or a new calendar day.
    static func runStartIds(_ messages: [Message], calendar: Calendar = .current) -> Set<String> {
        var starts = Set<String>()
        var previous: Message?
        for message in messages {
            if let previous,
               previous.senderId == message.senderId,
               message.createdAt.timeIntervalSince(previous.createdAt) <= maxGap,
               calendar.isDate(previous.createdAt, inSameDayAs: message.createdAt) {
                // Continues the run.
            } else {
                starts.insert(message.id)
            }
            previous = message
        }
        return starts
    }

    /// Ids of messages from a different person than the message right before them, which get
    /// `ThreadStyle.senderChangeSpacing` above. Unlike a run start, a time gap doesn't count.
    static func senderChangeIds(_ messages: [Message]) -> Set<String> {
        Set(zip(messages, messages.dropFirst()).compactMap { previous, message in
            !message.isSystem && changesSender(from: previous, to: message.senderId) ? message.id : nil
        })
    }

    /// False at the top of the thread and after a system line, which has its own space.
    static func changesSender(from previous: Message?, to senderId: String) -> Bool {
        guard let previous, !previous.isSystem else { return false }
        return previous.senderId != senderId
    }
}

enum ThreadDays {
    /// Ids of rows that get a date line above them: the first row, and every row from a later
    /// day than all rows before it. A photo that failed to send yesterday and still sits below
    /// today's messages gets none, so the lines never go back in time.
    static func startIds(_ rows: [(id: String, date: Date)], calendar: Calendar = .current) -> Set<String> {
        var starts = Set<String>()
        var nextDay: Date?
        for row in rows {
            if let nextDay, row.date < nextDay { continue }
            starts.insert(row.id)
            nextDay = calendar.dateInterval(of: .day, for: row.date)?.end
        }
        return starts
    }
}

/// Splits the thread into the rows of its lazy stack: a few messages each, and very long
/// messages on their own.
///
/// A lazy stack guesses the height of rows it hasn't laid out from those it has. With one row
/// per message, a message several screens tall makes it think every row is, and scrolling away
/// from that message then lays out a hundred or more rows at once to find its place: the thread
/// freezes (#170). A handful of messages is about as tall as a long one, so the guess stays close.
///
/// It has to be one lazy stack with nothing else beside it. With several, or with long messages
/// between them, SwiftUI loses its place when the thread updates and jumps away from the bottom,
/// on any letter typed in the message box (#175).
struct ThreadSegments {
    struct Segment: Identifiable, Equatable {
        let id: Int
        let isLong: Bool
        var messages: [Message]
    }

    /// Around a screen of text.
    static let longTextLength = 1200
    static let longLineCount = 30
    static let maxMessages = 10

    private var segmentIds: [String: Int] = [:]
    private var nextId = 0

    static func isLong(_ message: Message) -> Bool {
        guard !message.isDeleted, let text = message.text else { return false }
        let units = text.utf16
        return units.count > longTextLength || units.lazy.filter { $0 == 10 }.count >= longLineCount
    }

    /// The segment a message was in at the last update.
    func segmentId(of messageId: String) -> Int? {
        segmentIds[messageId]
    }

    /// The segments in order, none of them empty. Messages stay in their segment and it keeps
    /// its id while others are added before or after it, so its rows stay the same views.
    mutating func update(_ messages: [Message]) -> [Segment] {
        var groups: [(known: Int?, isLong: Bool, messages: [Message])] = []
        for message in messages {
            let isLong = Self.isLong(message)
            let known = segmentIds[message.id]
            if let last = groups.last, !isLong, !last.isLong,
               known.map({ $0 == last.known }) ?? (last.messages.count < Self.maxMessages) {
                groups[groups.count - 1].messages.append(message)
            } else {
                groups.append((known, isLong, [message]))
            }
        }
        var used = Set<Int>()
        var newIds: [String: Int] = [:]
        var segments: [Segment] = []
        for group in groups {
            let id: Int
            if let known = group.known, !used.contains(known) {
                id = known
            } else {
                id = nextId
                nextId += 1
            }
            used.insert(id)
            for message in group.messages { newIds[message.id] = id }
            segments.append(Segment(id: id, isLong: group.isLong, messages: group.messages))
        }
        segmentIds = newIds
        return segments
    }
}

/// Reaction counts under a message; tap one to see who reacted. New ones pop in when the change
/// is animated.
struct TapbackSummaryRow: View {
    @Environment(\.threadSurface) private var surface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let aggregates: [TapbackAggregate]
    let onInspect: (TapbackAggregate) -> Void

    var body: some View {
        WrappingRow(spacing: 4) {
            ForEach(aggregates) { item in
                Button {
                    onInspect(item)
                } label: {
                    Text("\(item.tapback.emoji) \(item.count)")
                        .font(.caption2)
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(item.count)))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(pillFill(item), in: Capsule())
                        .overlay {
                            if surface.isOverPhoto, item.includesCurrentUser {
                                Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .transition(transition)
            }
        }
        // For a message's first reaction, which brings the whole row with it.
        .transition(transition)
    }

    private var transition: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)
    }

    private func pillFill(_ item: TapbackAggregate) -> Color {
        if surface.isOverPhoto { return ThreadGlass.panel() }
        return item.includesCurrentUser ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemBackground)
    }
}

/// A sender's profile color as an accent on the thread or a Notes card: their name, a bar,
/// a card edge. Any `#RRGGBB` works; a color too close to what is behind it is mixed toward
/// black (light mode) or white (dark mode) just until it reads clearly.
enum ProfileAccent {
    typealias RGB = (r: Double, g: Double, b: Double)

    /// WCAG AA for normal text.
    static let minContrast = 4.5
    /// For bars and edges, which only have to be seen, so they stay truer to the picked color.
    static let minEdgeContrast = 1.5
    static let noteTintOpacity = 0.22

    /// `Color.appBackground`.
    static func threadBackground(dark: Bool) -> RGB {
        dark ? (20.0 / 255, 21.0 / 255, 24.0 / 255) : (1, 1, 1)
    }

    /// `secondarySystemBackground`, tinted.
    static func noteBackground(tint: RGB, dark: Bool) -> RGB {
        let gray: Double = (dark ? 28 : 242) / 255
        let blue: Double = (dark ? 30 : 247) / 255
        return mix((gray, gray, blue), tint, noteTintOpacity)
    }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let la = ProfileBubbleColors.luminance(a)
        let lb = ProfileBubbleColors.luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func readable(
        _ color: RGB, on background: RGB, dark: Bool, minContrast: Double = minContrast
    ) -> RGB {
        let target: RGB = dark ? (1, 1, 1) : (0, 0, 0)
        for step in 0..<20 {
            let candidate = mix(color, target, Double(step) / 20)
            if contrast(candidate, background) >= minContrast { return candidate }
        }
        return target
    }

    /// A bar or frame on the plain thread background.
    static func edgeOnThread(_ hex: String) -> Color {
        let color = rgb(hex)
        return dynamic {
            readable(color, on: threadBackground(dark: $0), dark: $0, minContrast: minEdgeContrast)
        }
    }

    /// The edge of a Notes card tinted with the same color.
    static func edgeOnNote(_ hex: String) -> Color {
        let color = rgb(hex)
        return dynamic {
            readable(color, on: noteBackground(tint: color, dark: $0), dark: $0, minContrast: minEdgeContrast)
        }
    }

    /// A Notes card tinted with the color.
    static func noteCard(_ hex: String) -> Color {
        let color = rgb(hex)
        return dynamic { noteBackground(tint: color, dark: $0) }
    }

    /// A name on the plain thread background.
    static func onThread(_ hex: String) -> Color {
        let color = rgb(hex)
        return dynamic { readable(color, on: threadBackground(dark: $0), dark: $0) }
    }

    /// A name on a Notes card tinted with the same color.
    static func onNote(_ hex: String) -> Color {
        let color = rgb(hex)
        return dynamic { readable(color, on: noteBackground(tint: color, dark: $0), dark: $0) }
    }

    /// Same fallback as the avatar circle when the stored color is invalid.
    private static func rgb(_ hex: String) -> RGB {
        ProfileBubbleColors.rgb(hex) ?? (0.18, 0.38, 0.31)
    }

    static func mix(_ a: RGB, _ b: RGB, _ amount: Double) -> RGB {
        (a.r + (b.r - a.r) * amount, a.g + (b.g - a.g) * amount, a.b + (b.b - a.b) * amount)
    }

    private static func dynamic(_ color: @escaping (_ dark: Bool) -> RGB) -> Color {
        Color(uiColor: UIColor { traits in
            let value = color(traits.userInterfaceStyle == .dark)
            return UIColor(red: value.r, green: value.g, blue: value.b, alpha: 1)
        })
    }
}

/// Centered, subtle line for a chat event ("Kraig added Logan"). Looks the same in every
/// thread style. Its only action is opening the shared list it is about.
struct SystemMessageRow: View {
    let text: String
    var systemImage: String?
    var onOpen: (() -> Void)?
    @Environment(\.threadSurface) private var surface

    var body: some View {
        if let onOpen {
            Button(action: onOpen) {
                line.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the list.")
        } else {
            line
        }
    }

    private var label: Text {
        guard let systemImage else { return Text(text) }
        return Text("\(Image(systemName: systemImage)) \(text)")
    }

    private var line: some View {
        label
            .accessibilityLabel(text)
            .font(.caption)
            .foregroundStyle(surface.captionStyle)
            .multilineTextAlignment(.center)
            .modifier(PhotoChip())
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 6)
    }
}

/// Centered date line above the first message of a day. Looks the same in every thread style.
struct DayDividerRow: View {
    let title: String
    @Environment(\.threadSurface) private var surface

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(surface.captionStyle)
            .modifier(PhotoChip())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Above the first message that arrived since the user last read the thread.
struct UnreadDividerRow: View {
    @Environment(\.threadSurface) private var surface

    var body: some View {
        HStack(spacing: 8) {
            line
            Text("Unread")
                .font(.caption.weight(.semibold))
                .foregroundStyle(surface.captionStyle)
                .modifier(PhotoChip())
                .layoutPriority(1)
            line
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Unread messages")
        .accessibilityAddTraits(.isHeader)
    }

    private var line: some View {
        Rectangle()
            .fill(Color.accentFill)
            .frame(height: 1)
    }
}

/// Floats over the thread while the last read message is further up.
struct JumpToLastReadButton: View {
    /// Older messages are loading on the way there.
    let isLoading: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.onAccentFill)
                } else {
                    Image(systemName: "arrow.up")
                }
                Text("Last read")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.onAccentFill)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.accentFill, in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel(isLoading ? "Loading older messages" : "Jump to last read message")
    }
}

/// One message row for the Left Aligned, Compact, Notes and Sticky Note styles.
/// (Bubbles uses `MessageBubbleView`.)
struct StyledMessageRow: View {
    let style: ThreadStyle
    let message: Message
    let senderName: String
    let senderAvatar: MessageSenderAvatar
    /// Left Aligned: first message of a sender run, which shows photo and name.
    var startsRun: Bool = true
    /// Decides which day a deleted message's time names; moves on at midnight.
    var now = Date()
    var statusText: String? = nil
    var currentUid: String = ""
    var tombstoneText: String? = nil
    /// The message this one replies to.
    var replyQuote: ReplyQuote? = nil
    var onOpenOriginal: () -> Void = {}
    /// Results to show when the message is a poll.
    var pollResults: PollResults? = nil
    var canVote = true
    var onVote: (Int) -> Void = { _ in }
    var onShowVotes: () -> Void = {}
    /// Set when the message is a game's card.
    var gameCard: GameCardInfo? = nil
    var onLongPress: () -> Void = {}
    var onInspect: (TapbackAggregate) -> Void = { _ in }
    var onOpenMedia: () -> Void = {}
    var effects: MessageEffectPlayer? = nil

    @Environment(\.threadSurface) private var surface

    /// Sticky Note: paper grows with the reader's text size.
    @ScaledMetric(relativeTo: .body) private var stickyTextScale: CGFloat = 1

    static let leftAlignedAvatarSize: CGFloat = 36
    static let leftAlignedGutter: CGFloat = 8
    static let accentBarWidth: CGFloat = 3
    /// Compact, over a background image: from the row's edge to the avatar.
    static let compactPanelInset: CGFloat = 8
    /// From the avatar column to the text: the sender's color bar and the space after it.
    static let leftAlignedBarInset: CGFloat = 10

    var body: some View {
        switch style {
        case .bubbles, .leftAligned: leftAligned
        case .compact: compact
        case .notes: notes
        case .stickyNote: stickyNote
        }
    }

    // MARK: Shared pieces

    private var aggregates: [TapbackAggregate] {
        message.isDeleted ? [] : TapbackLogic.aggregates(from: message.tapbacks, currentUid: currentUid)
    }

    /// The sender's name in their profile color. Deleted messages stay neutral, and over a
    /// background image the panel's tint and edge carry the color instead.
    private var nameColor: Color {
        if message.isDeleted || surface.isOverPhoto { return .primary }
        return style == .notes
            ? ProfileAccent.onNote(senderAvatar.colorHex)
            : ProfileAccent.onThread(senderAvatar.colorHex)
    }

    private var avatar: some View {
        AvatarView(
            name: senderAvatar.name,
            colorHex: senderAvatar.colorHex,
            photoURL: senderAvatar.photoURL,
            size: avatarSize
        )
    }

    private var avatarSize: CGFloat {
        switch style {
        case .compact: return 20
        case .notes, .stickyNote: return 24
        default: return Self.leftAlignedAvatarSize
        }
    }

    @ViewBuilder
    private var reactionsAndStatus: some View {
        let aggregates = aggregates
        if !aggregates.isEmpty {
            TapbackSummaryRow(aggregates: aggregates, onInspect: onInspect)
        }
        let statusText = message.isDeleted ? nil : statusText
        if message.isEdited || statusText != nil {
            HStack(spacing: 6) {
                if message.isEdited {
                    Text(MessageEditing.editedLabel)
                        .foregroundStyle(surface.captionStyle)
                }
                if let statusText {
                    Text(statusText)
                        .foregroundStyle(surface.captionStyle)
                }
            }
            .font(.caption2)
        }
    }

    @ViewBuilder
    private var quote: some View {
        if let replyQuote {
            ReplyQuoteView(quote: replyQuote, onTap: onOpenOriginal, onLongPress: onLongPress)
        }
    }

    @ViewBuilder
    private var nonTextContent: some View {
        if message.isDeleted {
            DeletedMessageBubble(
                text: tombstoneText ?? MessageDeletion.deletedLabel,
                timeText: MessageDeletion.tombstoneTimeText(for: message, now: now)
            )
        } else if message.isVoice {
            VoiceMessageBubble(
                message: message,
                currentUid: currentUid,
                background: voiceBackground,
                fill: surface.isOverPhoto ? voiceBackground.opacity(0.4) : nil,
                compact: style == .compact,
                onLongPress: onLongPress
            )
        } else if message.isGif, let gif = message.gif {
            GifBubbleContent(gif: gif, onLongPress: onLongPress)
        } else if let pollResults {
            PollBubbleContent(
                results: pollResults,
                canVote: canVote,
                onVote: onVote,
                onShowVotes: onShowVotes,
                onLongPress: onLongPress
            )
            .background(
                surface.isOverPhoto ? voiceBackground.opacity(0.4) : voiceBackground,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        } else if let gameCard {
            GameCardContent(info: gameCard, onLongPress: onLongPress)
                .background(
                    surface.isOverPhoto ? voiceBackground.opacity(0.4) : voiceBackground,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
        } else {
            MediaBubbleContent(message: message, onOpen: onOpenMedia, onLongPress: onLongPress)
                // The sticky note's paper is only as wide as the photo.
                .saveButton(for: message, style == .stickyNote ? .onTop : .after)
        }
    }

    /// Notes and Sticky Note are already colored, so the voice pill is lighter there.
    private var voiceBackground: Color {
        if surface.isOverPhoto { return Color(.systemBackground) }
        switch style {
        case .notes, .stickyNote: return Color(.systemBackground).opacity(0.7)
        default: return .appSurface
        }
    }

    /// Rows whose content is not plain text: tombstones, photos/videos, GIFs, polls, games, voice messages.
    private var hasNonTextContent: Bool {
        message.isDeleted || message.isMedia || message.isVoice || message.isGif || pollResults != nil
            || gameCard != nil
    }

    /// Over a background image, the profile color for this message's panel.
    private var panelTintHex: String? {
        message.isDeleted ? nil : senderAvatar.colorHex
    }

    private var bodyText: String {
        MessageHelpers.previewText(for: message)
    }

    private var richText: RichText {
        MessageHelpers.richText(for: message)
    }

    /// A link's card would give away what Invisible Ink hides.
    private var linkPreviewText: String {
        effects?.isHidden(message) == true ? "" : richText.text
    }

    private var mentionedNames: [String] { Array(message.mentions.values) }

    /// Roughly what is behind the text, to keep the text colors people pick visible on it.
    private var textBackground: Color {
        if surface.isOverPhoto, style != .stickyNote { return ThreadGlass.panel(tintHex: panelTintHex) }
        switch style {
        case .notes: return ProfileAccent.noteCard(senderAvatar.colorHex)
        case .stickyNote: return stickyPaper
        default: return .appBackground
        }
    }

    // MARK: Left Aligned

    private var leftAligned: some View {
        HStack(alignment: .top, spacing: Self.leftAlignedGutter) {
            if startsRun {
                avatar
            } else {
                Color.clear.frame(width: Self.leftAlignedAvatarSize, height: 1)
            }
            VStack(alignment: .leading, spacing: 3) {
                if startsRun {
                    Text(senderName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(nameColor)
                        .lineLimit(1)
                }
                quote
                if hasNonTextContent {
                    nonTextContent
                } else {
                    FormattedMessageText(richText: richText, background: textBackground, mentionedNames: mentionedNames)
                        .accessibilityLabel(startsRun ? bodyText : "\(senderName): \(bodyText)")
                        .invisibleInk(message, player: effects)
                        .linkPreview(for: linkPreviewText)
                        .messageEffectMarkerBeside(message, player: effects)
                        .frame(maxWidth: contentMaxWidth, alignment: .leading)
                        .contentShape(Rectangle())
                        .onMessageLongPress(text: richText.text, perform: onLongPress)
                        .messageEffectTap(message, player: effects)
                }
                reactionsAndStatus
            }
            .environment(\.threadSurface, surface.inside)
            .frame(maxWidth: contentMaxWidth, alignment: .leading)
            .padding(.leading, Self.leftAlignedBarInset)
            .padding(.trailing, surface.isOverPhoto ? 10 : 0)
            .padding(.vertical, surface.isOverPhoto ? 6 : 0)
            .background {
                if surface.isOverPhoto {
                    ThreadPanelBackground(tintHex: panelTintHex, edgeWidth: Self.accentBarWidth)
                }
            }
            .overlay(alignment: .leading) {
                // On every message, since only the first of a run shows the name.
                if !message.isDeleted, !surface.isOverPhoto {
                    Capsule()
                        .fill(ProfileAccent.edgeOnThread(senderAvatar.colorHex))
                        .frame(width: Self.accentBarWidth)
                        .accessibilityHidden(true)
                }
            }
            .messageMenuTarget(id: message.id)
            .messageEffect(message, player: effects)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, startsRun ? 8 : 0)
    }

    /// Left Aligned: panels over a background image hug their message to show more of it.
    private var contentMaxWidth: CGFloat? {
        surface.isOverPhoto ? nil : .infinity
    }

    // MARK: Compact

    private var compact: some View {
        HStack(alignment: .top, spacing: 6) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                if hasNonTextContent {
                    Text(senderName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(nameColor)
                        .lineLimit(1)
                    quote
                    nonTextContent
                } else {
                    quote
                    compactText
                        .linkPreview(for: linkPreviewText)
                        .messageEffectMarkerBeside(message, player: effects)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onMessageLongPress(text: richText.text, perform: onLongPress)
                        .messageEffectTap(message, player: effects)
                }
                reactionsAndStatus
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.threadSurface, surface.inside)
        .padding(.vertical, surface.isOverPhoto ? 5 : 1)
        .padding(.horizontal, surface.isOverPhoto ? Self.compactPanelInset : 0)
        .background {
            if surface.isOverPhoto {
                ThreadPanelBackground(tintHex: panelTintHex, edgeWidth: Self.accentBarWidth, cornerRadius: 10)
            }
        }
        .messageMenuTarget(id: message.id)
        .messageEffect(message, player: effects)
    }

    /// Name and message on one line. Lists, aligned lines, big emoji and Invisible Ink (which
    /// leaves the name uncovered) go below the name.
    @ViewBuilder
    private var compactText: some View {
        let richText = richText
        let name = Text(senderName).fontWeight(.semibold).foregroundStyle(nameColor)
        let isOnNameLine = message.effect != .invisibleInk && BigEmoji.count(in: richText) == nil
        if isOnNameLine, richText.isPlain, MessageLinks.links(in: richText.text).isEmpty,
           MessageMentions.ranges(in: richText.text, names: mentionedNames).isEmpty {
            Text("\(name)  \(Text(verbatim: bodyText))")
                .font(.footnote)
        } else if isOnNameLine, richText.hasPlainParagraphs {
            FormattedMessageText(
                richText: richText, font: .footnote, prefix: Text("\(name)  "), background: textBackground,
                mentionedNames: mentionedNames
            )
        } else {
            VStack(alignment: .leading, spacing: 2) {
                name
                    .font(.footnote)
                    .lineLimit(1)
                FormattedMessageText(richText: richText, font: .footnote, background: textBackground, mentionedNames: mentionedNames)
                    .invisibleInk(message, player: effects)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Notes

    /// A slight, stable tilt per message so the stack looks hand-placed.
    private var tilt: Double {
        guard !message.isDeleted else { return 0 }
        let sum = message.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return [-0.8, 0.6, -0.4, 0.8][sum % 4]
    }

    private var noteTint: Color {
        message.isDeleted ? .clear : AvatarPalette.color(from: senderAvatar.colorHex).opacity(ProfileAccent.noteTintOpacity)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                avatar
                Text(senderName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            quote
            if hasNonTextContent {
                nonTextContent
            } else {
                FormattedMessageText(richText: richText, background: textBackground, mentionedNames: mentionedNames)
                    .invisibleInk(message, player: effects)
                    .linkPreview(for: linkPreviewText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onMessageLongPress(text: richText.text, perform: onLongPress)
                    .messageEffectTap(message, player: effects)
            }
            reactionsAndStatus
        }
        .environment(\.threadSurface, surface.inside)
        .padding(12)
        .padding(.leading, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { noteCard }
        .messageMenuTarget(id: message.id)
        .messageEffectBadge(message, player: effects, onLongPress: onLongPress)
        .messageEffect(message, player: effects)
        .rotationEffect(.degrees(tilt))
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var noteCard: some View {
        if surface.isOverPhoto {
            ThreadPanelBackground(tintHex: panelTintHex, edgeWidth: 5, cornerRadius: 16)
                .background { OuterShadow(cornerRadius: 16, opacity: 0.25, radius: 3, y: 2) }
        } else {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            ZStack {
                shape.fill(Color(.secondarySystemBackground))
                shape.fill(noteTint)
                if !message.isDeleted {
                    Rectangle()
                        .fill(ProfileAccent.edgeOnNote(senderAvatar.colorHex))
                        .frame(width: 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .clipShape(shape)
                }
            }
            .shadow(color: .black.opacity(message.isDeleted ? 0 : 0.12), radius: 3, x: 0, y: 2)
        }
    }

    // MARK: Sticky Note

    /// Space between the paper's edge and what is written on it.
    private static let stickyPadding: CGFloat = 12

    private var stickyWidth: CGFloat {
        if message.isDeleted { return 210 * stickyTextScale }
        if message.isVoice { return 240 }
        if pollResults != nil || gameCard != nil { return 280 }
        if message.isMedia || message.isGif {
            // A very narrow photo still leaves room for the sender's name.
            let width = message.gif?.width ?? message.width
            let height = message.gif?.height ?? message.height
            return max(160, ImageSizing.bubbleSize(width: width, height: height).width
                + Self.stickyPadding * 2)
        }
        let hasLargeText = richText.styles.contains { $0.size == .large }
        let textWidth = StickyNote.textWidth(characterCount: bodyText.count * (hasLargeText ? 2 : 1))
        let hasPreview = LinkPreviewRules.url(in: richText.text)
            .map { LinkPreviewStore.shared.entry(for: $0).preview != nil } ?? false
        // A link's card, a quote and big emoji need more room than a very short message.
        let emojiWidth: CGFloat = (BigEmoji.count(in: richText) ?? 0) > 1 ? 230 : 0
        return max(textWidth, emojiWidth, hasPreview ? 260 : 0, replyQuote == nil ? 0 : 210) * stickyTextScale
    }

    private var stickyPaper: Color {
        let rgb = message.isDeleted ? (0.92, 0.92, 0.92) : StickyNote.paper(for: message.id).rgb
        return surface.isOverPhoto ? ThreadGlass.paper(rgb) : Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }

    /// The sender's profile color, on the tape and behind their name. Deleted notes stay gray.
    private var stickyAccent: (fill: Color, text: Color) {
        if message.isDeleted { return (Color(white: 0.8), .black) }
        guard let colors = ProfileBubbleColors(hex: senderAvatar.colorHex) else {
            return (AvatarPalette.color(from: senderAvatar.colorHex), .white)
        }
        return (colors.background, colors.foreground)
    }

    private var stickyNote: some View {
        let note = StickyNote(id: message.id)
        let width = stickyWidth
        // Text and tombstone notes are at least square-ish; photos and voice fit their content.
        let isPaperSized = message.isDeleted || !hasNonTextContent
        return StickyNoteLayout(note: note, noteWidth: width, minHeight: isPaperSized ? min(width, 200) * 0.75 : 0) {
            stickyPaperNote
                .messageMenuTarget(id: message.id)
                .messageEffectBadge(message, player: effects, onLongPress: onLongPress)
                .messageEffect(message, player: effects)
                .visualEffect { content, geometry in
                    content.rotationEffect(.degrees(note.angle(for: geometry.size)))
                }
        }
    }

    @ViewBuilder
    private var stickyPaperNote: some View {
        let accent = stickyAccent
        let paperNote = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                avatar
                Text(senderName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(accent.text)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(accent.fill, in: Capsule())
                    .overlay(Capsule().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
            }
            quote
            if hasNonTextContent {
                nonTextContent
            } else {
                FormattedMessageText(richText: richText, font: .handwriting, background: textBackground, mentionedNames: mentionedNames)
                    .fixedSize(horizontal: false, vertical: true)
                    .invisibleInk(message, player: effects)
                    .linkPreview(for: linkPreviewText)
            }
            Spacer(minLength: 0)
            reactionsAndStatus
        }
        .foregroundStyle(.black)
        .environment(\.threadSurface, surface.inside)
        .padding(Self.stickyPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(stickyPaper)
                .overlay {
                    // The bottom edge lifts off the board a little.
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.06)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                }
                .shadow(color: .black.opacity(surface.isOverPhoto ? 0 : 0.25), radius: 4, x: 1, y: 4)
                .background {
                    if surface.isOverPhoto {
                        OuterShadow(cornerRadius: 3, opacity: 0.35, radius: 4, x: 1, y: 4)
                    }
                }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(accent.fill.opacity(0.9))
                .overlay(Rectangle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                .frame(width: 64, height: 16)
                .offset(y: -8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        // Paper is light in dark mode too, so everything on it uses its light colors.
        .environment(\.colorScheme, .light)

        if hasNonTextContent {
            // Photos, polls, games and voice messages handle their own touches.
            paperNote
        } else {
            paperNote
                .contentShape(Rectangle())
                .onMessageLongPress(text: richText.text, perform: onLongPress)
                .messageEffectTap(message, player: effects)
        }
    }
}

/// Where and how one sticky note sits. Everything comes from the message id, so a note
/// keeps its spot and angle when the thread reloads or new messages arrive.
struct StickyNote: Equatable, Sendable {
    enum Paper: CaseIterable {
        case yellow, pink, blue, green, orange

        var rgb: ProfileAccent.RGB {
            switch self {
            case .yellow: return (1.00, 0.93, 0.54)
            case .pink: return (1.00, 0.76, 0.84)
            case .blue: return (0.69, 0.87, 0.98)
            case .green: return (0.77, 0.92, 0.66)
            case .orange: return (1.00, 0.81, 0.58)
            }
        }
    }

    /// Farthest a turned note's corners may stick out past each side of its own frame.
    static let maxSideOverhang: CGFloat = 10

    /// 0 is the left edge of the thread, 1 the right edge.
    let position: Double
    /// Degrees, between 1.5 and 5 either way. See `angle(for:)`.
    let tilt: Double

    init(id: String) {
        let hash = Self.stableHash(id)
        position = Double(hash & 0xFFFF) / Double(0xFFFF)
        let amount = 1.5 + 3.5 * Double((hash >> 16) & 0xFFFF) / Double(0xFFFF)
        tilt = (hash >> 32) & 1 == 0 ? amount : -amount
    }

    static func paper(for id: String) -> Paper {
        Paper.allCases[Int((stableHash(id) >> 40) % UInt64(Paper.allCases.count))]
    }

    /// The tilt, eased off on tall notes so their corners stay on screen.
    func angle(for size: CGSize) -> Double {
        guard size.height > 0 else { return tilt }
        let limit = asin(min(1, 2 * Self.maxSideOverhang / size.height)) * 180 / .pi
        return min(max(tilt, -limit), limit)
    }

    /// How far the turned note reaches past its own frame on each side, and above and below.
    func overhang(for size: CGSize) -> CGSize {
        let radians = abs(angle(for: size)) * .pi / 180
        return CGSize(
            width: max(0, (size.width * cos(radians) + size.height * sin(radians) - size.width) / 2),
            height: max(0, (size.width * sin(radians) + size.height * cos(radians) - size.height) / 2)
        )
    }

    /// Left edge of the note's own frame, keeping the turned note inside `containerWidth`.
    func originX(noteSize: CGSize, containerWidth: CGFloat) -> CGFloat {
        let side = overhang(for: noteSize).width
        let free = max(0, containerWidth - noteSize.width - side * 2)
        return side + free * position
    }

    /// Wider paper for longer messages.
    static func textWidth(characterCount: Int) -> CGFloat {
        switch characterCount {
        case ...60: return 170
        case ...160: return 210
        default: return 260
        }
    }

    /// FNV-1a with a final mix. Swift's own `Hasher` changes on every launch.
    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        hash = (hash ^ (hash >> 30)) &* 0xbf58_476d_1ce4_e5b9
        hash = (hash ^ (hash >> 27)) &* 0x94d0_49bb_1331_11eb
        return hash ^ (hash >> 31)
    }
}

/// A full-width row holding one sticky note at its spot, with room for its turned corners.
struct StickyNoteLayout: Layout {
    let note: StickyNote
    let noteWidth: CGFloat
    let minHeight: CGFloat

    private func noteSize(containerWidth: CGFloat, subview: LayoutSubview) -> CGSize {
        let width = max(0, min(noteWidth, containerWidth - StickyNote.maxSideOverhang * 2))
        let height = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return CGSize(width: width, height: max(height, minHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let naturalWidth = noteWidth + StickyNote.maxSideOverhang * 2
        let containerWidth = proposal.width.map { $0.isFinite ? $0 : naturalWidth } ?? naturalWidth
        let size = noteSize(containerWidth: containerWidth, subview: subview)
        return CGSize(width: containerWidth, height: size.height + note.overhang(for: size).height * 2)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let size = noteSize(containerWidth: bounds.width, subview: subview)
        subview.place(
            at: CGPoint(
                x: bounds.minX + note.originX(noteSize: size, containerWidth: bounds.width),
                y: bounds.minY + note.overhang(for: size).height
            ),
            anchor: .topLeading,
            proposal: ProposedViewSize(size)
        )
    }
}

/// Picker rows for the Chat info / Group info screen.
struct ThreadStylePickerSection: View {
    @Binding var selection: ThreadStyle
    /// Without Yak Yak Plus only the default style can be chosen; the others call `onLocked`.
    let isLocked: Bool
    let onLocked: () -> Void

    var body: some View {
        Section {
            ForEach(ThreadStyle.allCases) { style in
                let needsPlus = isLocked && style != .defaultStyle
                Button {
                    if needsPlus { onLocked() } else { selection = style }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(style.title)
                                .foregroundStyle(.primary)
                            Text(style.summary)
                                .font(.caption)
                                .foregroundStyle(Color.smallPrint)
                        }
                        Spacer()
                        if style == selection {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                        }
                        if needsPlus { PlusLock() }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(style == selection ? .isSelected : [])
            }
        } header: {
            Text("Thread style")
        } footer: {
            Text("Changes how this chat looks for everyone in it.")
                .foregroundStyle(Color.smallPrint)
        }
    }
}
