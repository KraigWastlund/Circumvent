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

/// Fonts of message text in the thread styles.
enum MessageTextFont {
    case body
    /// Compact.
    case footnote
    /// Sticky Note's handwriting.
    case handwriting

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

/// A message's text with its formatting and tappable links. Plain messages without links look
/// exactly like a plain `Text`.
struct FormattedMessageText: View {
    let richText: RichText
    var font: MessageTextFont = .body
    /// Put in front of the text on the same line. Only for text without lists or alignment.
    var prefix: Text?
    /// What is behind the text, to keep picked colors visible.
    let background: Color
    /// The surrounding text color. Links need it spelled out, or they get the app's tint.
    var textColor: Color = .primary

    @Environment(\.self) private var environment
    @ScaledMetric(relativeTo: .body) private var markerWidth: CGFloat = 18

    var body: some View {
        if richText.isPlain, MessageLinks.links(in: richText.text).isEmpty {
            Text(verbatim: richText.text)
                .font(font.font(for: .plain, lightBase: false))
        } else if richText.hasPlainParagraphs {
            let text = Text(Self.attributed(richText, font: font, background: backgroundRGB, textColor: textColor))
            if let prefix {
                Text("\(prefix.font(font.font(for: .plain, lightBase: false)))\(text)")
            } else {
                text
            }
        } else {
            lines
        }
    }

    private var backgroundRGB: RichTextColors.RGB {
        let color = background.resolve(in: environment)
        return (Double(color.red), Double(color.green), Double(color.blue))
    }

    private var lines: some View {
        let ranges = richText.lineRanges
        let numbers = richText.listNumbers
        let rgb = backgroundRGB
        let hasBold = Self.hasBold(richText)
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
                            richText, in: ranges[index], font: font, background: rgb, textColor: textColor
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

    private static func hasBold(_ richText: RichText) -> Bool {
        richText.styles.contains { $0.bold }
    }

    static func attributed(
        _ richText: RichText,
        in range: Range<Int>? = nil,
        font: MessageTextFont,
        background: RichTextColors.RGB,
        textColor: Color
    ) -> AttributedString {
        let hasBold = hasBold(richText)
        let links = MessageLinks.links(in: richText.text)
        var result = AttributedString()
        for run in richText.runs(in: range ?? 0..<richText.length) {
            let style = run.style
            for piece in pieces(of: run.range, links: links) {
                var part = AttributedString(richText.string(in: piece.range))
                part.swiftUI.font = font.font(for: style, lightBase: hasBold)
                // Links are underlined in the text's own color: readable on every bubble.
                if style.underline || piece.url != nil { part.swiftUI.underlineStyle = .single }
                if style.strikethrough { part.swiftUI.strikethroughStyle = .single }
                if let rgb = style.highlight?.rgb {
                    part.swiftUI.backgroundColor = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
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

    /// Cuts a run of one style where links start and end.
    private static func pieces(of range: Range<Int>, links: [MessageLink]) -> [(range: Range<Int>, url: URL?)] {
        var result: [(range: Range<Int>, url: URL?)] = []
        var start = range.lowerBound
        for link in links where link.range.overlaps(range) {
            let linked = link.range.clamped(to: range)
            if start < linked.lowerBound { result.append((start..<linked.lowerBound, nil)) }
            result.append((linked, link.url))
            start = linked.upperBound
        }
        if start < range.upperBound { result.append((start..<range.upperBound, nil)) }
        return result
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
                .simultaneousGesture(
                    LongPressGesture()
                        .onChanged { _ in firedAt = nil }
                        .onEnded { _ in
                            firedAt = Date()
                            action()
                        }
                )
        } else {
            content.onLongPressGesture(perform: action)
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
