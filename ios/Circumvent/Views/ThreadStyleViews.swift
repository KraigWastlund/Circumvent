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

/// A sender's profile color as an accent on the thread or a Notes card: their name, a bar,
/// a card edge. Any `#RRGGBB` works; a color too close to what is behind it is mixed toward
/// black (light mode) or white (dark mode) just until it reads clearly.
enum ProfileAccent {
    typealias RGB = (r: Double, g: Double, b: Double)

    /// WCAG AA for normal text.
    static let minContrast = 4.5
    static let noteTintOpacity = 0.22

    /// `systemBackground` and `secondarySystemBackground`.
    static func threadBackground(dark: Bool) -> RGB {
        dark ? (0, 0, 0) : (1, 1, 1)
    }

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

    static func readable(_ color: RGB, on background: RGB, dark: Bool) -> RGB {
        let target: RGB = dark ? (1, 1, 1) : (0, 0, 0)
        for step in 0..<20 {
            let candidate = mix(color, target, Double(step) / 20)
            if contrast(candidate, background) >= minContrast { return candidate }
        }
        return target
    }

    /// Accent on the plain thread background.
    static func onThread(_ hex: String) -> Color {
        let color = rgb(hex)
        return dynamic { readable(color, on: threadBackground(dark: $0), dark: $0) }
    }

    /// Accent on a Notes card tinted with the same color.
    static func onNote(_ hex: String) -> Color {
        let color = rgb(hex)
        return dynamic { readable(color, on: noteBackground(tint: color, dark: $0), dark: $0) }
    }

    /// Same fallback as the avatar circle when the stored color is invalid.
    private static func rgb(_ hex: String) -> RGB {
        ProfileBubbleColors.rgb(hex) ?? (0.18, 0.38, 0.31)
    }

    private static func mix(_ a: RGB, _ b: RGB, _ amount: Double) -> RGB {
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
    static let accentBarWidth: CGFloat = 3
    /// From the avatar column to the text: the sender's color bar and the space after it.
    static let leftAlignedBarInset: CGFloat = 10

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

    /// The sender's name in their profile color. Deleted messages stay neutral.
    private var nameColor: Color {
        if message.isDeleted { return .primary }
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
        if let statusText, !message.isDeleted {
            Text(statusText)
                .font(.caption2)
                .foregroundStyle(.secondary)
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
                            .foregroundStyle(nameColor)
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
            .padding(.leading, Self.leftAlignedBarInset)
            .overlay(alignment: .leading) {
                // On every message, since only the first of a run shows the name.
                if !message.isDeleted {
                    Capsule()
                        .fill(ProfileAccent.onThread(senderAvatar.colorHex))
                        .frame(width: Self.accentBarWidth)
                        .accessibilityHidden(true)
                }
            }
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
                        .foregroundStyle(nameColor)
                        .lineLimit(1)
                    nonTextContent
                } else {
                    Text("\(Text(senderName).fontWeight(.semibold).foregroundStyle(nameColor))  \(Text(verbatim: bodyText))")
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
        .padding(.leading, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            ZStack {
                shape.fill(Color(.secondarySystemBackground))
                shape.fill(noteTint)
                if !message.isDeleted {
                    Rectangle()
                        .fill(ProfileAccent.onNote(senderAvatar.colorHex))
                        .frame(width: 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .clipShape(shape)
                }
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
