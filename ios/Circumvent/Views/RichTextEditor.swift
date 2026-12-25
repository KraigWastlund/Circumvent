import Observation
import SwiftUI
import UIKit

/// Everything in the editor's text view that decides how a character looks.
private struct RichTextAttributes: Hashable {
    var style: RichTextStyle
    var paragraph: RichTextParagraph
}

/// Edits a `RichText` in a text view. The formatting lives here, not in the text view's
/// attributes: every text change is mirrored into `richText`, and the attributes are made
/// from that. So autocorrect, dictation and paste can't lose or invent formatting.
@MainActor
@Observable
final class RichTextEditorController: NSObject, UITextViewDelegate, NSTextStorageDelegate {
    private(set) var richText: RichText
    /// Formatting of the selection, or of what is typed next.
    private(set) var currentStyle = RichTextStyle.plain
    private(set) var currentParagraph = RichTextParagraph.plain
    /// The name being typed at the cursor.
    private(set) var mentionQuery: MessageMentions.Query?

    /// Made on first use: SwiftUI creates and throws away controllers when it re-creates views.
    @ObservationIgnored private(set) lazy var textView = makeTextView()
    @ObservationIgnored private let mentions: MentionHighlighter
    @ObservationIgnored private var typingStyle = RichTextStyle.plain
    @ObservationIgnored private var lastSelection: NSRange?
    /// The last undoable color change, so dragging through the color picker is one undo step.
    @ObservationIgnored private var colorChangeSelection: NSRange?

    private static let attributesKey = NSAttributedString.Key("RichTextAttributes")
    static let listIndent: CGFloat = 30

    /// - Parameter mentionPeople: Who can be mentioned. Nobody when editing a sent message, whose
    ///   mentions can't change.
    init(_ richText: RichText, mentionPeople: [MentionCandidate] = [], plainMentions: PlainMentions? = nil) {
        self.richText = richText
        mentions = MentionHighlighter(plain: plainMentions ?? PlainMentions())
        super.init()
        mentions.people = mentionPeople
        mentions.onMadePlain = { [weak self] in self?.refresh() }
    }

    // MARK: Formatting

    func toggle(_ keyPath: WritableKeyPath<RichTextStyle, Bool>) {
        let value = !currentStyle[keyPath: keyPath]
        updateStyle { $0[keyPath: keyPath] = value }
    }

    func setHighlight(_ highlight: RichTextStyle.Highlight?) {
        updateStyle { $0.highlight = highlight }
    }

    func setSize(_ size: RichTextStyle.Size) {
        updateStyle { $0.size = size }
    }

    func setColor(_ hex: String?) {
        updateStyle(isColor: true) { $0.colorHex = hex }
    }

    /// Turns the list off when the selected lines already are one.
    func toggleList(_ list: RichTextParagraph.List) {
        let value = currentParagraph.list == list ? .none : list
        updateParagraphs { $0.list = value }
    }

    func setAlignment(_ alignment: RichTextParagraph.Alignment) {
        updateParagraphs { $0.alignment = alignment }
    }

    private func updateStyle(isColor: Bool = false, _ change: (inout RichTextStyle) -> Void) {
        let selection = textView.selectedRange
        guard selection.length > 0 else {
            change(&typingStyle)
            refresh()
            return
        }
        if !isColor || colorChangeSelection != selection { registerUndo() }
        colorChangeSelection = isColor ? selection : nil
        richText.updateStyle(in: selection, change)
        applyAttributes()
        refresh()
    }

    private func updateParagraphs(_ change: (inout RichTextParagraph) -> Void) {
        registerUndo()
        colorChangeSelection = nil
        richText.updateParagraphs(in: textView.selectedRange, change)
        applyAttributes()
        refresh()
    }

    private func registerUndo() {
        let before = richText
        textView.undoManager?.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                // Undo steps run in order, so the words are the same as they were then.
                guard controller.richText.units == before.units else { return }
                controller.registerUndo()
                controller.colorChangeSelection = nil
                controller.richText = before
                controller.applyAttributes()
                controller.refresh()
            }
        }
    }

    /// Replaces the name being typed with a mention.
    func insertMention(_ name: String) {
        guard textView.replaceMention(with: name, query: currentMentionQuery) else { return }
        mentions.picked(name)
        textDidChange()
    }

    /// The final text. Ends dictation first, which can still add its last words.
    func finish() -> RichText {
        _ = KeyboardDictation.endIfActive()
        syncText()
        return richText
    }

    // MARK: Text changes

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // Return on an empty list item ends the list, like in Notes.
        if text == "\n", range.length == 0, endList(at: range.location, onlyIfEmpty: true) { return false }
        applyTypingAttributes()
        mentions.willChange(range, to: text)
        return true
    }

    /// Takes the line at `location` out of its list. False when it isn't in one.
    fileprivate func endList(at location: Int, onlyIfEmpty: Bool) -> Bool {
        let line = richText.lineIndex(at: location)
        let range = richText.lineRanges[line]
        guard richText.paragraphs[line].list != .none,
              location == range.lowerBound,
              !onlyIfEmpty || range.isEmpty else { return false }
        updateParagraphs { $0.list = .none }
        return true
    }

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let old = NSRange(location: editedRange.location, length: editedRange.length - delta)
        let text = (textStorage.string as NSString).substring(with: editedRange)
        let added = richText.replace(old, with: text, style: typingStyle)
        colorChangeSelection = nil

        // Undo and redo put text back with the attributes it had.
        if let undoManager = textView.undoManager, undoManager.isUndoing || undoManager.isRedoing {
            for index in added where index < textStorage.length {
                guard let attributes = textStorage.attribute(Self.attributesKey, at: index, effectiveRange: nil)
                        as? RichTextAttributes else { continue }
                richText.setStyle(attributes.style, at: index)
                let line = richText.lineIndex(at: index)
                if richText.lineRanges[line].lowerBound == index {
                    richText.updateParagraphs(in: NSRange(location: index, length: 0)) { $0 = attributes.paragraph }
                }
            }
        }
        // The storage can't be changed while it is still processing this edit. Usually
        // `textViewDidChange` is first, but not every change is reported there.
        DispatchQueue.main.async { [weak self] in self?.textDidChange() }
    }

    func textViewDidChange(_ textView: UITextView) {
        textDidChange()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        let selection = textView.selectedRange
        guard selection != lastSelection else { return }
        lastSelection = selection
        // On an empty line, typing goes on in the style it had.
        if selection.length == 0, let style = richText.typingStyle(at: selection.location) {
            typingStyle = style
        }
        refresh()
    }

    private func textDidChange() {
        syncText()
        applyAttributes()
        mentions.textChanged()
        refresh()
    }

    /// A safety net: the words always are what the text view shows.
    private func syncText() {
        let text = textView.text ?? ""
        if richText.text != text { richText.sync(to: text) }
    }

    private func refresh() {
        let selection = textView.selectedRange
        let style = selection.length > 0 ? richText.commonStyle(in: selection) : typingStyle
        let lines = richText.lineIndexes(in: selection)
        var paragraph = richText.paragraphs[lines.lowerBound]
        for other in richText.paragraphs[lines] {
            if other.list != paragraph.list { paragraph.list = .none }
            if other.alignment != paragraph.alignment { paragraph.alignment = .left }
        }
        if style != currentStyle { currentStyle = style }
        if paragraph != currentParagraph { currentParagraph = paragraph }
        let query = currentMentionQuery
        if query != mentionQuery { mentionQuery = query }
        applyTypingAttributes()
        textView.showMarkers(for: richText)
    }

    private var currentMentionQuery: MessageMentions.Query? {
        MessageMentions.query(
            in: textView.text ?? "", selection: textView.selectedRange,
            people: mentions.people, plain: mentions.plain.keys
        )
    }

    // MARK: Attributes

    private func applyTypingAttributes() {
        let line = richText.lineIndex(at: textView.selectedRange.location)
        textView.typingAttributes = Self.attributes(
            RichTextAttributes(style: typingStyle, paragraph: richText.paragraphs[line])
        )
    }

    /// Changes only what looks wrong, so normal typing doesn't disturb autocorrect.
    private func applyAttributes() {
        // Text still being composed (e.g. Japanese) has its own look until it is confirmed.
        guard textView.markedTextRange == nil else { return }
        let storage = textView.textStorage
        guard storage.length == richText.length else { return }
        storage.beginEditing()
        for (index, line) in richText.lineRanges.enumerated() {
            // The line break belongs to the line it ends.
            let whole = line.lowerBound..<min(line.upperBound + 1, richText.length)
            for run in richText.runs(in: whole) {
                let wanted = RichTextAttributes(style: run.style, paragraph: richText.paragraphs[index])
                let range = NSRange(location: run.range.lowerBound, length: run.range.count)
                var isRight = true
                storage.enumerateAttribute(Self.attributesKey, in: range) { value, _, stop in
                    if value as? RichTextAttributes != wanted {
                        isRight = false
                        stop.pointee = true
                    }
                }
                if !isRight { storage.setAttributes(Self.attributes(wanted), range: range) }
            }
        }
        storage.endEditing()
    }

    private static func attributes(_ value: RichTextAttributes) -> [NSAttributedString.Key: Any] {
        let style = value.style
        var result: [NSAttributedString.Key: Any] = [
            attributesKey: value,
            .font: font(for: style),
            .foregroundColor: textColor(for: style),
            .paragraphStyle: paragraphStyle(for: value.paragraph)
        ]
        if style.underline { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.strikethrough { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let highlight = style.highlight { result[.backgroundColor] = highlight.uiColor }
        return result
    }

    static func font(for style: RichTextStyle) -> UIFont {
        let textStyle: UIFont.TextStyle
        switch style.size {
        case .small: textStyle = .footnote
        case .normal: textStyle = .body
        case .large: textStyle = .title2
        }
        let base = UIFont.preferredFont(forTextStyle: textStyle)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if style.bold { traits.insert(.traitBold) }
        if style.italic { traits.insert(.traitItalic) }
        guard !traits.isEmpty, let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: descriptor, size: 0)
    }

    private static func textColor(for style: RichTextStyle) -> UIColor {
        guard style.colorHex != nil || style.highlight != nil else { return .label }
        return UIColor { traits in
            let background = ProfileAccent.threadBackground(dark: traits.userInterfaceStyle == .dark)
            guard let rgb = RichTextColors.text(for: style, on: background) else { return .label }
            return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        }
    }

    private static func paragraphStyle(for paragraph: RichTextParagraph) -> NSParagraphStyle {
        let result = NSMutableParagraphStyle()
        switch paragraph.alignment {
        case .left: result.alignment = .natural
        case .center: result.alignment = .center
        case .right: result.alignment = .right
        }
        if paragraph.list != .none {
            result.firstLineHeadIndent = listIndent
            result.headIndent = listIndent
        }
        return result
    }

    // MARK: Text view

    private func makeTextView() -> RichTextView {
        let view = RichTextView()
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = .label
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.textContainerInset = UIEdgeInsets(top: 8, left: 12, bottom: 16, right: 12)
        // A gray suggestion would be part of the text view's text.
        view.inlinePredictionType = .no
        view.accessibilityLabel = "Message"
        view.text = richText.text
        // The text view may change line breaks and the like; go with what it shows.
        if view.text != richText.text { richText.sync(to: view.text ?? "") }
        view.selectedRange = NSRange(location: richText.length, length: 0)
        view.onDeleteAtLineStart = { [weak self] location in
            self?.endList(at: location, onlyIfEmpty: false) ?? false
        }
        typingStyle = richText.typingStyle(at: richText.length) ?? .plain
        view.delegate = self
        view.textStorage.delegate = self
        view.onLayout = { [weak self] in self?.mentions.layout() }
        mentions.attach(to: view)
        // After this getter returned the view.
        DispatchQueue.main.async { [weak self] in self?.textDidChange() }
        return view
    }
}

extension RichTextStyle.Highlight {
    var uiColor: UIColor { UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1) }
}

/// Draws the bullets and numbers of lists next to the text, and lets Delete at the start of a
/// list item remove its bullet.
final class RichTextView: UITextView {
    fileprivate var onDeleteAtLineStart: ((Int) -> Bool)?
    /// Scrolled or resized.
    fileprivate var onLayout: (() -> Void)?
    private let markers = ListMarkersView()
    private var wantsFocus = true

    init() {
        super.init(frame: .zero, textContainer: nil)
        markers.textView = self
        addSubview(markers)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate func showMarkers(for richText: RichText) {
        let ranges = richText.lineRanges
        let numbers = richText.listNumbers
        markers.items = richText.paragraphs.indices.compactMap { index in
            guard richText.paragraphs[index].list != .none else { return nil }
            return ListMarkersView.Item(
                location: ranges[index].lowerBound,
                text: numbers[index].map { "\($0)." } ?? "•"
            )
        }
        markers.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Runs while scrolling too: covers just what is visible.
        if markers.frame != bounds { markers.frame = bounds }
        markers.setNeedsDisplay()
        onLayout?()
    }

    override func deleteBackward() {
        let selection = selectedRange
        if selection.length == 0, markedTextRange == nil, onDeleteAtLineStart?(selection.location) == true { return }
        super.deleteBackward()
    }

    /// Opens with the keyboard up.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, wantsFocus else { return }
        wantsFocus = false
        DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
    }
}

private final class ListMarkersView: UIView {
    struct Item {
        var location: Int
        var text: String
    }

    weak var textView: UITextView?
    var items: [Item] = []

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let textView else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.preferredFont(forTextStyle: .body),
            .foregroundColor: UIColor.label
        ]
        for item in items {
            guard let position = textView.position(from: textView.beginningOfDocument, offset: item.location) else { continue }
            // Works on empty lines too, where there is no text to measure.
            let caret = convert(textView.caretRect(for: position), from: textView)
            if caret.maxY < bounds.minY { continue }
            if caret.minY > bounds.maxY { break }
            let text = item.text as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: caret.minX - 7 - size.width, y: caret.midY - size.height / 2), withAttributes: attributes)
        }
    }
}

/// The text view with the formatting buttons under it, or without Yak Yak Plus a button that
/// opens the paywall. Formatting the text already has is kept.
struct RichTextEditor: View {
    let controller: RichTextEditorController
    /// Suggested while their name is being typed.
    var mentionCandidates: [MentionCandidate] = []
    @State private var showPaywall = false

    var body: some View {
        let suggestions = MessageMentions.suggestions(for: controller.mentionQuery, people: mentionCandidates)
        VStack(spacing: 0) {
            RichTextInput(controller: controller)
            if !suggestions.isEmpty {
                MentionSuggestionsView(people: suggestions) { controller.insertMention($0.name) }
            }
            Divider()
            if PlusStore.shared.hasPlus {
                RichTextToolbar(controller: controller)
            } else {
                Button { showPaywall = true } label: {
                    HStack {
                        Label("Format Text", systemImage: "textformat")
                        PlusLock()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

private struct RichTextInput: UIViewRepresentable {
    let controller: RichTextEditorController

    func makeUIView(context: Context) -> RichTextView { controller.textView }

    func updateUIView(_ view: RichTextView, context: Context) {}
}

private struct RichTextToolbar: View {
    let controller: RichTextEditorController
    @Environment(\.colorScheme) private var colorScheme

    private var style: RichTextStyle { controller.currentStyle }
    private var paragraph: RichTextParagraph { controller.currentParagraph }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                toggle("Bold", "bold", isOn: style.bold) { controller.toggle(\.bold) }
                    .keyboardShortcut("b")
                toggle("Italic", "italic", isOn: style.italic) { controller.toggle(\.italic) }
                    .keyboardShortcut("i")
                toggle("Underline", "underline", isOn: style.underline) { controller.toggle(\.underline) }
                    .keyboardShortcut("u")
                toggle("Strikethrough", "strikethrough", isOn: style.strikethrough) { controller.toggle(\.strikethrough) }
                highlightMenu
                colorControls
            }
            HStack(spacing: 4) {
                sizeMenu
                toggle("Bulleted list", "list.bullet", isOn: paragraph.list == .bullet) { controller.toggleList(.bullet) }
                toggle("Numbered list", "list.number", isOn: paragraph.list == .number) { controller.toggleList(.number) }
                toggle("Align left", "text.alignleft", isOn: paragraph.alignment == .left) { controller.setAlignment(.left) }
                toggle("Center", "text.aligncenter", isOn: paragraph.alignment == .center) { controller.setAlignment(.center) }
                toggle("Align right", "text.alignright", isOn: paragraph.alignment == .right) { controller.setAlignment(.right) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        // Bigger icons wouldn't fit next to each other; VoiceOver reads the labels.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func toggle(
        _ title: String, _ systemImage: String, isOn: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            icon(systemImage, isOn: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func icon(_ systemImage: String, isOn: Bool) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(isOn ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(
                isOn ? Color.accentColor.opacity(0.18) : Color.appSurface,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
    }

    private var highlightMenu: some View {
        Menu {
            ForEach(RichTextStyle.Highlight.allCases, id: \.self) { highlight in
                Button {
                    controller.setHighlight(highlight)
                } label: {
                    Label {
                        Text(highlight.rawValue.capitalized)
                    } icon: {
                        Image(uiImage: Self.swatch(highlight.uiColor, isOn: style.highlight == highlight))
                    }
                }
            }
            Button {
                controller.setHighlight(nil)
            } label: {
                Label("No Highlight", systemImage: "circle.slash")
            }
        } label: {
            icon("highlighter", isOn: style.highlight != nil)
        }
        .accessibilityLabel("Highlight")
        .accessibilityValue(style.highlight?.rawValue.capitalized ?? "None")
    }

    private static func swatch(_ color: UIColor, isOn: Bool) -> UIImage {
        let name = isOn ? "checkmark.circle.fill" : "circle.fill"
        return UIImage(systemName: name)?.withTintColor(color, renderingMode: .alwaysOriginal) ?? UIImage()
    }

    @ViewBuilder
    private var colorControls: some View {
        ColorPicker("Text color", selection: Binding(
            get: { style.colorHex.flatMap(Color.init(hex:)) ?? (colorScheme == .dark ? .white : .black) },
            set: { if let hex = AvatarPalette.hex(from: $0) { controller.setColor(hex) } }
        ), supportsOpacity: false)
        .labelsHidden()
        .frame(maxWidth: .infinity, minHeight: 40)
        if style.colorHex != nil {
            toggle("Normal text color", "xmark", isOn: false) { controller.setColor(nil) }
        }
    }

    private var sizeMenu: some View {
        Menu {
            Picker("Text size", selection: Binding(get: { style.size }, set: { controller.setSize($0) })) {
                Text("Small").tag(RichTextStyle.Size.small)
                Text("Normal").tag(RichTextStyle.Size.normal)
                Text("Large").tag(RichTextStyle.Size.large)
            }
        } label: {
            icon("textformat.size", isOn: style.size != .normal)
        }
        .accessibilityLabel("Text size")
        .accessibilityValue(style.size.rawValue.capitalized)
    }
}
