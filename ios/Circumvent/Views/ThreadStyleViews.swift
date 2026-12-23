import SwiftUI

/// How a chat's thread looks. Any member picks it in Chat info / Group info; it is stored
/// on the chat document (`threadStyle`), so every member sees the same style.
/// Raw values are the Firestore wire values and must match `firestore.rules`.
enum ThreadStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case bubbles
    case leftAligned
    case compact
    case notes

    static let defaultStyle: ThreadStyle = .bubbles

    /// The style to show: the chat's shared style, else what this device saved for the
    /// chat before styles were shared, else the default.
    static func resolved(shared: ThreadStyle?, local: ThreadStyle?) -> ThreadStyle {
        shared ?? local ?? defaultStyle
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bubbles: return "Bubbles"
        case .leftAligned: return "Left Aligned"
        case .compact: return "Compact"
        case .notes: return "Notes"
        }
    }

    var summary: String {
        switch self {
        case .bubbles: return "Yours on the right, others on the left."
        case .leftAligned: return "Everyone on the left, grouped by sender."
        case .compact: return "One tight line per message."
        case .notes: return "Each message on its own card."
        }
    }

    /// Space between rows in the thread.
    var rowSpacing: CGFloat {
        switch self {
        case .bubbles: return 8
        case .leftAligned: return 2
        case .compact: return 4
        case .notes: return 10
        }
    }
}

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
}

/// Text bubble fill from a person's profile color, with black or white text
/// picked by contrast. The fill is a fixed color, so this holds in light and dark mode.
struct ProfileBubbleColors: Equatable {
    let background: Color
    let foreground: Color

    init?(hex: String?) {
        guard let hex, let rgb = Self.rgb(hex) else { return nil }
        background = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        foreground = Self.prefersDarkText(rgb) ? .black : .white
    }

    static func rgb(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    static func luminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.r) + 0.7152 * linear(rgb.g) + 0.0722 * linear(rgb.b)
    }

    static func contrastWithWhite(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        1.05 / (luminance(rgb) + 0.05)
    }

    /// Black text when it contrasts better than white.
    static func prefersDarkText(_ rgb: (r: Double, g: Double, b: Double)) -> Bool {
        (luminance(rgb) + 0.05) / 0.05 > contrastWithWhite(rgb)
    }
}

/// Reaction counts under a message; tap one to see who reacted.
struct TapbackSummaryRow: View {
    let aggregates: [TapbackAggregate]
    let onInspect: (TapbackAggregate) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(aggregates) { item in
                Button {
                    onInspect(item)
                } label: {
                    Text("\(item.tapback.emoji) \(item.count)")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(item.includesCurrentUser ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemBackground), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Centered, subtle line for a chat event ("Kraig added Logan"). Looks the same in every
/// thread style and has no actions.
struct SystemMessageRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 6)
    }
}

/// One message row for the Left Aligned, Compact and Notes styles.
/// (Bubbles uses `MessageBubbleView`.)
struct StyledMessageRow: View {
    let style: ThreadStyle
    let message: Message
    let senderName: String
    let senderAvatar: MessageSenderAvatar
    /// Left Aligned: first message of a sender run, which shows photo, name and time.
    var startsRun: Bool = true
    var statusText: String? = nil
    var currentUid: String = ""
    var tombstoneText: String? = nil
    var onLongPress: () -> Void = {}
    var onInspect: (TapbackAggregate) -> Void = { _ in }
    var onOpenMedia: () -> Void = {}

    static let leftAlignedAvatarSize: CGFloat = 36
    static let leftAlignedGutter: CGFloat = 8

    var body: some View {
        switch style {
        case .bubbles, .leftAligned: leftAligned
        case .compact: compact
        case .notes: notes
        }
    }

    // MARK: Shared pieces

    private var aggregates: [TapbackAggregate] {
        message.isDeleted ? [] : TapbackLogic.aggregates(from: message.tapbacks, currentUid: currentUid)
    }

    private var timeText: String {
        RelativeTimestamp.messageTime(from: message.createdAt)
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
        case .notes: return 24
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
                        .foregroundStyle(.tertiary)
                }
                if let statusText {
                    Text(statusText)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption2)
        }
    }

    @ViewBuilder
    private var nonTextContent: some View {
        if message.isDeleted {
            DeletedMessageBubble(
                text: tombstoneText ?? MessageDeletion.deletedLabel,
                timeText: MessageDeletion.tombstoneTimeText(for: message)
            )
        } else if message.isVoice {
            VoiceMessageBubble(
                message: message,
                currentUid: currentUid,
                background: voiceBackground,
                compact: style == .compact,
                onLongPress: onLongPress
            )
        } else {
            MediaBubbleContent(message: message, onOpen: onOpenMedia, onLongPress: onLongPress)
        }
    }

    /// Notes cards are already tinted, so the voice pill sits on a lighter card color there.
    private var voiceBackground: Color {
        style == .notes ? Color(.systemBackground).opacity(0.7) : Color(.secondarySystemBackground)
    }

    /// Rows whose content is not plain text: tombstones, photos/videos, voice messages.
    private var hasNonTextContent: Bool {
        message.isDeleted || message.isMedia || message.isVoice
    }

    private var bodyText: String {
        MessageHelpers.previewText(for: message)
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
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(senderName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(timeText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if hasNonTextContent {
                    nonTextContent
                } else {
                    Text(bodyText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onLongPressGesture(perform: onLongPress)
                        .accessibilityLabel(startsRun ? bodyText : "\(senderName): \(bodyText), \(timeText)")
                }
                reactionsAndStatus
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, startsRun ? 8 : 0)
    }

    // MARK: Compact

    private var compact: some View {
        HStack(alignment: .top, spacing: 6) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                if hasNonTextContent {
                    Text(senderName)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    nonTextContent
                } else {
                    Text("\(Text(senderName).fontWeight(.semibold))  \(Text(verbatim: bodyText))")
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onLongPressGesture(perform: onLongPress)
                }
                reactionsAndStatus
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(timeText)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
        }
        .padding(.vertical, 1)
    }

    // MARK: Notes

    /// A slight, stable tilt per message so the stack looks hand-placed.
    private var tilt: Double {
        guard !message.isDeleted else { return 0 }
        let sum = message.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return [-0.8, 0.6, -0.4, 0.8][sum % 4]
    }

    private var noteTint: Color {
        message.isDeleted ? .clear : AvatarPalette.color(from: senderAvatar.colorHex).opacity(0.22)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                avatar
                Text(senderName)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !message.isDeleted {
                    Text(timeText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            if hasNonTextContent {
                nonTextContent
            } else {
                Text(bodyText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onLongPressGesture(perform: onLongPress)
            }
            reactionsAndStatus
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            ZStack {
                shape.fill(Color(.secondarySystemBackground))
                shape.fill(noteTint)
            }
            .shadow(color: .black.opacity(message.isDeleted ? 0 : 0.12), radius: 3, x: 0, y: 2)
        }
        .rotationEffect(.degrees(tilt))
        .padding(.horizontal, 4)
    }
}

/// Picker rows for the Chat info / Group info screen.
struct ThreadStylePickerSection: View {
    @Binding var selection: ThreadStyle

    var body: some View {
        Section {
            ForEach(ThreadStyle.allCases) { style in
                Button {
                    selection = style
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(style.title)
                                .foregroundStyle(.primary)
                            Text(style.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if style == selection {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                        }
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
        }
    }
}
