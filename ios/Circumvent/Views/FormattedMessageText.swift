import SwiftUI
import UIKit

/// Colors of formatted text, shared by the thread and the editor.
enum RichTextColors {
    typealias RGB = ProfileAccent.RGB

    /// Low, so picked colors stay as picked unless they would all but vanish.
    static let minContrast = 2.0

    /// The picked color, moved toward black or white only when it would hardly show on
    /// `background` (dark blue text in dark mode, or on a blue bubble).
    static func text(_ hex: String, on background: RGB) -> RGB? {
        ProfileBubbleColors.rgb(hex).map {
            ProfileAccent.readable(
                $0,
                on: background,
                dark: !ProfileBubbleColors.prefersDarkText(background),
                minContrast: minContrast
            )
        }
    }

    /// Color for text of `style`; nil keeps the surrounding text color.
    static func text(for style: RichTextStyle, on background: RGB) -> RGB? {
        if let hex = style.colorHex, let color = text(hex, on: style.highlight?.rgb ?? background) {
            return color
        }
        // Highlights are light in dark mode too.
        return style.highlight == nil ? nil : (0, 0, 0)
    }
}

extension ProfileBubbleColors {
    /// With the font color the sender picked, exactly as picked. nil or invalid is Auto.
    init?(hex: String?, textHex: String?) {
        guard let auto = ProfileBubbleColors(hex: hex) else { return nil }
        background = auto.background
        foreground = textHex.flatMap(Color.init(hex:)) ?? auto.foreground
    }

    /// Below this contrast the font color picker shows a hint, as on Android.
    static let minPickedContrast = 3.0

    static func isHardToRead(textHex: String?, on bubbleHex: String) -> Bool {
        guard let text = textHex.flatMap(rgb), let bubble = rgb(bubbleHex) else { return false }
        return ProfileAccent.contrast(text, bubble) < minPickedContrast
    }
}

/// Fonts of message text in the thread styles.
enum MessageTextFont {
    case body
    /// Compact.
    case footnote
    /// Sticky Note's handwriting.
    case handwriting

    /// Point size of a message of only `count` emoji. Fewer are bigger, and three with spaces
    /// between them still fit on a Sticky Note.
    func bigEmojiSize(count: Int) -> CGFloat {
        switch (self, count) {
        case (.footnote, 1): return 44
        case (.footnote, _): return 36
        case (_, 1): return 64
        case (_, 2): return 54
        default: return 46
        }
    }

    /// - Parameter lightBase: Handwriting is bold already, so in a message with bold parts the
    ///   other words get the light version.
    func font(for style: RichTextStyle, lightBase: Bool) -> Font {
        switch self {
        case .body:
            return Self.system(style, small: .footnote, normal: .body, large: .title2)
        case .footnote:
            return Self.system(style, small: .caption2, normal: .footnote, large: .title3)
        case .handwriting:
            let name = lightBase && !style.bold ? "Noteworthy-Light" : "Noteworthy-Bold"
            let size: CGFloat
            switch style.size {
            case .small: size = 13
            case .normal: size = 17
            case .large: size = 24
            }
            guard style.italic else { return .custom(name, size: size, relativeTo: .body) }
            // Noteworthy has no italic, so slant it.
            let slant = CGAffineTransform(a: 1, b: 0, c: 0.22, d: 1, tx: 0, ty: 0)
            let descriptor = UIFontDescriptor(name: name, size: size).withMatrix(slant)
            return Font(UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(descriptor: descriptor, size: size)))
        }
    }

    private static func system(_ style: RichTextStyle, small: Font, normal: Font, large: Font) -> Font {
        var font: Font
        switch style.size {
        case .small: font = small
        case .normal: font = normal
        case .large: font = large
        }
        if style.bold { font = font.bold() }
        if style.italic { font = font.italic() }
        return font
    }
}

/// Messages of only one to three emoji are shown big, almost like a picture (#234).
enum BigEmoji {
    static let maxCount = 3

    /// How many emoji the message has, or nil when it is not shown big: it has other text, more
    /// emoji, more lines, or formatting that shows on emoji.
    static func count(in richText: RichText) -> Int? {
        guard let count = count(in: richText.text), richText.hasPlainParagraphs,
              richText.styles.allSatisfy({
                  $0.size != .small && $0.highlight == nil && !$0.underline && !$0.strikethrough
              })
        else { return nil }
        return count
    }

    static func count(in text: String) -> Int? {
        var count = 0
        for character in text where character != " " {
            guard count < maxCount, isEmoji(character) else { return nil }
            count += 1
        }
        return count == 0 ? nil : count
    }

    /// Whether the character is drawn as a color emoji. Digits, ©, and the like count as emoji
    /// in Unicode, but are plain text unless they ask to be drawn as one.
    static func isEmoji(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        guard let first = scalars.first, first.properties.isEmoji,
              !scalars.contains("\u{FE0E}") else { return false }
        if first.isASCII { return scalars.contains("\u{20E3}") }
        return first.properties.isEmojiPresentation
            || scalars.dropFirst().contains { $0 == "\u{FE0F}" || $0.properties.isEmojiModifier }
    }
}

/// A message's text with its formatting, tappable links and mentions. Plain messages without
/// links or mentions look exactly like a plain `Text`.
struct FormattedMessageText: View {
    let richText: RichText
    var font: MessageTextFont = .body
    /// Put in front of the text on the same line. Only for text without lists or alignment.
    var prefix: Text?
    /// What is behind the text, to keep picked colors visible.
    let background: Color
    /// The surrounding text color. Links need it spelled out, or they get the app's tint.
    var textColor: Color = .primary
    /// Names that stand out; see `MessageMentions.ranges`.
    var mentionedNames: [String] = []

    @Environment(\.self) private var environment
    @ScaledMetric(relativeTo: .body) private var markerWidth: CGFloat = 18
    @ScaledMetric(relativeTo: .largeTitle) private var bigEmojiScale: CGFloat = 1

    var body: some View {
        let mentions = MessageMentions.ranges(in: richText.text, names: mentionedNames)
        if prefix == nil, let count = BigEmoji.count(in: richText) {
            Text(verbatim: richText.text)
                .font(.system(size: font.bigEmojiSize(count: count) * bigEmojiScale))
        } else if richText.isPlain, mentions.isEmpty, MessageLinks.links(in: richText.text).isEmpty {
            Text(verbatim: richText.text)
                .font(font.font(for: .plain, lightBase: false))
        } else if richText.hasPlainParagraphs {
            let text = Text(Self.attributed(
                richText, font: font, background: backgroundRGB, textColor: textColor, mentions: mentions
            ))
            if let prefix {
                Text("\(prefix.font(font.font(for: .plain, lightBase: false)))\(text)")
            } else {
                text
            }
        } else {
            lines(mentions: mentions)
        }
    }

    private var backgroundRGB: RichTextColors.RGB {
        let color = background.resolve(in: environment)
        return (Double(color.red), Double(color.green), Double(color.blue))
    }

    private func lines(mentions: [Range<Int>]) -> some View {
        let ranges = richText.lineRanges
        let numbers = richText.listNumbers
        let rgb = backgroundRGB
        let hasBold = Self.hasBold(richText, mentions: mentions)
        return AlignedLinesLayout(fillsWidth: richText.needsFullWidth) {
            ForEach(ranges.indices, id: \.self) { index in
                let paragraph = richText.paragraphs[index]
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if paragraph.list != .none {
                        Text(verbatim: numbers[index].map { "\($0)." } ?? "•")
                            .font(font.font(for: .plain, lightBase: hasBold))
                            .monospacedDigit()
                            .fixedSize()
                            .frame(minWidth: markerWidth, alignment: .trailing)
                    }
                    if ranges[index].isEmpty {
                        // Keeps the height of an empty line.
                        Text(verbatim: " ")
                            .font(font.font(for: .plain, lightBase: hasBold))
                    } else {
                        Text(Self.attributed(
                            richText, in: ranges[index], font: font, background: rgb, textColor: textColor,
                            mentions: mentions
                        ))
                            .multilineTextAlignment(paragraph.alignment.textAlignment)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .layoutValue(key: LineAlignmentKey.self, value: paragraph.alignment)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private static func hasBold(_ richText: RichText, mentions: [Range<Int>]) -> Bool {
        !mentions.isEmpty || richText.styles.contains { $0.bold }
    }

    static func attributed(
        _ richText: RichText,
        in range: Range<Int>? = nil,
        font: MessageTextFont,
        background: RichTextColors.RGB,
        textColor: Color,
        mentions: [Range<Int>] = []
    ) -> AttributedString {
        let hasBold = hasBold(richText, mentions: mentions)
        let links = MessageLinks.links(in: richText.text)
        var result = AttributedString()
        for run in richText.runs(in: range ?? 0..<richText.length) {
            for piece in pieces(of: run.range, links: links, mentions: mentions) {
                var style = run.style
                if piece.isMention { style.bold = true }
                var part = AttributedString(richText.string(in: piece.range))
                part.swiftUI.font = font.font(for: style, lightBase: hasBold)
                // Links are underlined in the text's own color: readable on every bubble.
                if style.underline || piece.url != nil { part.swiftUI.underlineStyle = .single }
                if style.strikethrough { part.swiftUI.strikethroughStyle = .single }
                if let rgb = style.highlight?.rgb {
                    part.swiftUI.backgroundColor = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
                } else if piece.isMention {
                    // A tint of the text's own color: visible on every bubble.
                    part.swiftUI.backgroundColor = textColor.opacity(0.15)
                }
                if let rgb = RichTextColors.text(for: style, on: background) {
                    part.swiftUI.foregroundColor = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
                } else if piece.url != nil {
                    part.swiftUI.foregroundColor = textColor
                }
                part.link = piece.url
                result += part
            }
        }
        return result
    }

    /// Cuts a run of one style where links and mentions start and end.
    private static func pieces(
        of range: Range<Int>, links: [MessageLink], mentions: [Range<Int>]
    ) -> [(range: Range<Int>, url: URL?, isMention: Bool)] {
        let inside = (links.map(\.range) + mentions)
            .flatMap { [$0.lowerBound, $0.upperBound] }
            .filter { $0 > range.lowerBound && $0 < range.upperBound }
        let cuts = Set(inside + [range.lowerBound, range.upperBound]).sorted()
        return zip(cuts, cuts.dropFirst()).map { start, end in
            (start..<end, links.first { $0.range.contains(start) }?.url, mentions.contains { $0.contains(start) })
        }
    }
}

extension View {
    /// Long press on a text message. Works on its links too, without also opening them.
    func onMessageLongPress(text: String, perform action: @escaping () -> Void) -> some View {
        modifier(MessageLongPress(hasLinks: !MessageLinks.links(in: text).isEmpty, action: action))
    }
}

private struct MessageLongPress: ViewModifier {
    let hasLinks: Bool
    let action: () -> Void

    /// When the current touch became a long press.
    @State private var firedAt: Date?

    func body(content: Content) -> some View {
        if hasLinks {
            content
                .environment(\.openURL, OpenURLAction { _ in
                    // Lifting the finger after a long press is not a tap on the link. The time
                    // limit is for taps that come without a touch, like VoiceOver's.
                    if let firedAt, Date().timeIntervalSince(firedAt) < 5 {
                        self.firedAt = nil
                        return .discarded
                    }
                    return .systemAction
                })
                // A link's own tap would win from `onLongPressGesture`.
                .modifier(LongPressBesideTaps(onTouch: { firedAt = nil }) {
                    firedAt = Date()
                    action()
                })
        } else {
            content.onLongPressGesture(perform: action)
        }
    }
}

/// Long press that leaves the taps inside the view alone.
private struct LongPressBesideTaps: ViewModifier {
    let onTouch: () -> Void
    let action: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // Since iOS 18, a simultaneous `LongPressGesture` keeps the scroll view around it
            // from scrolling when the finger starts on this view (#170).
            content.gesture(ScrollFriendlyLongPress(onTouch: onTouch, action: action))
        } else {
            content.simultaneousGesture(
                LongPressGesture()
                    .onChanged { _ in onTouch() }
                    .onEnded { _ in action() }
            )
        }
    }
}

@available(iOS 18.0, *)
struct ScrollFriendlyLongPress: UIGestureRecognizerRepresentable {
    /// A finger came down.
    let onTouch: () -> Void
    let action: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        context.coordinator.onTouch = onTouch
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        context.coordinator.onTouch = onTouch
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.state == .began { action() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTouch: () -> Void = {}

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            onTouch()
            return true
        }

        /// Next to a link's tap, but never next to scrolling: whichever starts first wins.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }
}

private extension RichTextParagraph.Alignment {
    var textAlignment: TextAlignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }
}

private struct LineAlignmentKey: LayoutValueKey {
    static let defaultValue = RichTextParagraph.Alignment.left
}

/// Stacks lines that each have their own alignment. As wide as the widest line, or as wide as
/// it may be when there is something to center or right-align.
private struct AlignedLinesLayout: Layout {
    let fillsWidth: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let line = ProposedViewSize(width: proposal.width, height: nil)
        var size = CGSize.zero
        for subview in subviews {
            let fitted = subview.sizeThatFits(line)
            size.width = max(size.width, fitted.width)
            size.height += fitted.height
        }
        if fillsWidth, let width = proposal.width { size.width = max(size.width, width) }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let line = ProposedViewSize(width: bounds.width, height: nil)
        var y = bounds.minY
        for subview in subviews {
            let size = subview.sizeThatFits(line)
            let free = max(0, bounds.width - size.width)
            let x: CGFloat
            switch subview[LineAlignmentKey.self] {
            case .left: x = 0
            case .center: x = free / 2
            case .right: x = free
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: y), proposal: ProposedViewSize(size))
            y += size.height
        }
    }
}
