import Observation
import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// The message field: a pill for one line, a rounded rectangle as it grows. Past the line
/// limit it scrolls inside and follows the cursor.
struct ComposerTextField: View {
    @Binding var text: String
    var controller: ComposerController?
    /// Who can be mentioned.
    var mentionPeople: [MentionCandidate] = []
    /// Photos pasted into the box, in order. Nil stands for one that couldn't be read.
    var onPastePhotos: (([Data?]) -> Void)?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.threadSurface) private var surface

    /// Half the one-line height at the default text size. Fixed (unlike a capsule), so the
    /// corners never curve into the first and last lines of a tall field.
    private static let cornerRadius: CGFloat = 18

    var body: some View {
        ComposerTextInput(
            text: $text,
            controller: controller,
            mentionPeople: mentionPeople,
            onPastePhotos: onPastePhotos,
            maxLines: Self.maxLines(
                isShortScreen: verticalSizeClass == .compact,
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
            ),
            isOverPhoto: surface.isOverPhoto
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            ThreadGlass.composerFill(on: surface),
            in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        )
    }

    /// Fewer lines where seven wouldn't fit above the keyboard: iPhone landscape and the
    /// accessibility text sizes.
    static func maxLines(isShortScreen: Bool, isAccessibilitySize: Bool) -> Int {
        switch (isShortScreen, isAccessibilitySize) {
        case (false, false): return 7
        case (false, true): return 4
        case (true, false): return 3
        case (true, true): return 1
        }
    }
}

/// Lets the chat screen take the message out of the box when Send is tapped, and see and
/// complete the mention being typed.
@MainActor
@Observable
final class ComposerController {
    @ObservationIgnored fileprivate(set) weak var inputView: ComposerInputView?
    /// The name being typed at the cursor.
    fileprivate(set) var mentionQuery: MessageMentions.Query?
    /// Names to keep as plain text. Emptied when the text is taken.
    @ObservationIgnored let plainMentions = PlainMentions()
    /// Goes up when the user makes a name plain text, which doesn't change the text.
    fileprivate(set) var madePlainCount = 0

    /// Brings up the keyboard.
    func focus() {
        inputView?.textView.becomeFirstResponder()
    }

    /// The text as it is now. Nil when no box is on screen.
    func currentText() -> String? {
        inputView?.currentText()
    }

    /// The final text, leaving the box empty. Nil when no box is on screen.
    func takeText() -> String? {
        inputView?.takeText()
    }

    /// Replaces the mention being typed with the whole name.
    func insertMention(_ name: String) {
        inputView?.insertMention(name)
    }
}

private struct ComposerTextInput: UIViewRepresentable {
    @Binding var text: String
    let controller: ComposerController?
    let mentionPeople: [MentionCandidate]
    let onPastePhotos: (([Data?]) -> Void)?
    let maxLines: Int
    let isOverPhoto: Bool

    func makeUIView(context: Context) -> ComposerInputView {
        ComposerInputView(plainMentions: controller?.plainMentions)
    }

    func updateUIView(_ view: ComposerInputView, context: Context) {
        controller?.inputView = view
        view.onTextChange = { text = $0 }
        view.isOverPhoto = isOverPhoto
        view.onPastePhotos = onPastePhotos
        view.onMentionQueryChange = { [weak controller] in controller?.mentionQuery = $0 }
        view.onMadePlain = { [weak controller] in controller?.madePlainCount += 1 }
        view.mentionPeople = mentionPeople
        view.showText(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerInputView, context: Context) -> CGSize? {
        // Any width is fine when none is proposed; the row always proposes one.
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 200, height: 0)).width
        guard width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: uiView.height(forWidth: width, maxLines: maxLines))
    }
}

/// Holds the message text view. A SwiftUI `TextField` isn't enough here: iOS dictation keeps
/// writing into the field it started in after Send clears it (#7). Owning the text view means
/// a dictated message can be sent by swapping in a fresh one, so late words land in the
/// discarded view. Words that still follow the keyboard into the new one are caught by
/// `DictationEcho`.
final class ComposerInputView: UIView, UITextViewDelegate, NSTextStorageDelegate {
    var onTextChange: ((String) -> Void)?
    var onPastePhotos: (([Data?]) -> Void)? {
        didSet { textView.onPastePhotos = onPastePhotos }
    }
    var onMentionQueryChange: ((MessageMentions.Query?) -> Void)?
    var onMadePlain: (() -> Void)?
    var mentionPeople: [MentionCandidate] {
        get { mentions.people }
        set {
            guard newValue != mentions.people else { return }
            mentions.people = newValue
            updateMentionQuery()
        }
    }
    /// A stronger placeholder where a photo shows through the box.
    var isOverPhoto = false {
        didSet {
            guard isOverPhoto != oldValue else { return }
            placeholder.textColor = isOverPhoto ? UIColor(Color.smallPrint) : .placeholderText
        }
    }
    private(set) var textView = ComposerTextView()

    private let placeholder = UILabel()
    private let mentions: MentionHighlighter
    private let now: () -> Date
    private var echo = DictationEcho()
    /// Text last exchanged with `onTextChange` / `showText`.
    private var knownText = ""
    /// Whole words were added at once, as dictation does (so do swipe typing and suggestions).
    private var hasWordInserts = false
    /// The keyboard reported dictation while the current text was entered.
    private var sawDictation = false
    /// Last given to `onMentionQueryChange`.
    private var mentionQuery: MessageMentions.Query?

    init(plainMentions: PlainMentions? = nil, now: @escaping () -> Date = Date.init) {
        self.now = now
        mentions = MentionHighlighter(plain: plainMentions ?? PlainMentions())
        super.init(frame: .zero)
        mentions.onMadePlain = { [weak self] in
            self?.updateMentionQuery()
            self?.onMadePlain?()
        }
        placeholder.text = "Yak"
        placeholder.font = .preferredFont(forTextStyle: .body)
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false
        addSubview(placeholder)
        install(textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows text set by the app. Ignored when it is only the app repeating what the box reported.
    func showText(_ text: String) {
        guard text != knownText else { return }
        echo.reset()
        hasWordInserts = false
        sawDictation = false
        knownText = text
        setText(text)
    }

    func currentText() -> String {
        syncFromTextView()
        return textView.text ?? ""
    }

    /// Returns the final text and leaves the box empty, with the keyboard still up.
    func takeText() -> String {
        syncFromTextView()
        let shown = textView.text ?? ""
        let mayBeDictated = hasWordInserts || sawDictation || textView.isDictating
        let wasDictating = sawDictation || textView.isDictating
        var final = shown

        if mayBeDictated {
            let old = textView
            let new = ComposerTextView()
            stopObserving(old)
            install(new)
            layoutTextView()
            // Moving the keyboard to the new view ends dictation in the old one, which can add
            // its last words. It can also drop words that weren't final; keep those.
            if old.isFirstResponder { new.becomeFirstResponder() }
            let ended = old.text ?? ""
            if ended.count > shown.count { final = ended }
            old.removeFromSuperview()
        } else {
            setText("")
        }

        hasWordInserts = false
        sawDictation = false
        echo.messageSent(final, mayBeDictated: mayBeDictated, wasDictating: wasDictating, now: now())
        report("")
        return final
    }

    func height(forWidth width: CGFloat, maxLines: Int) -> CGFloat {
        let lineHeight = (textView.font ?? .preferredFont(forTextStyle: .body)).lineHeight
        let content = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return ceil(min(max(content, lineHeight), lineHeight * CGFloat(maxLines)))
    }

    // MARK: Mentions

    func insertMention(_ name: String) {
        // Picked on purpose, so never late dictation. First, because replacing reports the change.
        echo.reset()
        guard textView.replaceMention(with: name, query: currentMentionQuery) else { return }
        mentions.picked(name)
        syncFromTextView()
        updateMentionQuery()
    }

    func textViewDidChangeSelection(_ changed: UITextView) {
        updateMentionQuery()
    }

    private var currentMentionQuery: MessageMentions.Query? {
        MessageMentions.query(
            in: textView.text ?? "", selection: textView.selectedRange,
            people: mentions.people, plain: mentions.plain.keys
        )
    }

    /// Later, because this can run while SwiftUI is updating the box.
    private func updateMentionQuery() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let query = currentMentionQuery
            guard query != mentionQuery else { return }
            mentionQuery = query
            onMentionQueryChange?(query)
        }
    }

    // MARK: Text changes

    func textView(_ changed: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if changed === textView { mentions.willChange(range, to: text) }
        return true
    }

    func textViewDidChange(_ changed: UITextView) {
        guard changed === textView else { return }
        syncFromTextView()
    }

    /// Also catches text written without telling the delegate.
    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        // The storage can't be changed while it is still processing this edit.
        DispatchQueue.main.async { [weak self] in self?.syncFromTextView() }
    }

    private func syncFromTextView() {
        let text = textView.text ?? ""
        guard text != knownText else { return }

        let wasPasted = textView.isPasting
        if wasPasted {
            echo.reset()
        } else if echo.shouldClear(draft: text, now: now()) {
            setText("")
            hasWordInserts = false
            sawDictation = false
            report("")
            return
        }

        if text.isEmpty {
            hasWordInserts = false
            sawDictation = false
        } else {
            if !wasPasted, DictationEcho.insertedText(from: knownText, to: text).count > 1 {
                hasWordInserts = true
            }
            if textView.isDictating { sawDictation = true }
        }
        report(text)
    }

    private func report(_ text: String) {
        mentions.textChanged()
        updateMentionQuery()
        placeholder.isHidden = !(textView.text ?? "").isEmpty
        invalidateIntrinsicContentSize()
        guard text != knownText else { return }
        knownText = text
        onTextChange?(text)
    }

    private func setText(_ text: String) {
        updateMentionQuery()
        textView.text = text
        mentions.textChanged()
        placeholder.isHidden = !text.isEmpty
        invalidateIntrinsicContentSize()
    }

    // MARK: Text view

    private func install(_ view: ComposerTextView) {
        textView = view
        view.delegate = self
        view.onPastePhotos = onPastePhotos
        view.textStorage.delegate = self
        view.accessibilityLabel = placeholder.text
        placeholder.isHidden = false
        addSubview(view)
        view.onLayout = { [weak self] in self?.mentions.layout() }
        mentions.attach(to: view)
    }

    private func stopObserving(_ view: ComposerTextView) {
        view.delegate = nil
        view.textStorage.delegate = nil
        view.onLayout = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutTextView()
    }

    private func layoutTextView() {
        placeholder.frame = CGRect(
            x: 0, y: 0, width: bounds.width, height: ceil(placeholder.font.lineHeight)
        )
        guard textView.frame != bounds else { return }
        textView.frame = bounds
        textView.layoutIfNeeded()
        // The view scrolls for a new line before it grows to fit it; undo that.
        let maxOffset = max(0, textView.contentSize.height - bounds.height)
        if textView.contentOffset.y > maxOffset {
            textView.contentOffset.y = maxOffset
        }
    }
}

extension UITextView {
    /// Replaces the name being typed with "@name " and puts the cursor after it. False when
    /// there is none. `query` is read after text still being composed is confirmed.
    func replaceMention(with name: String, query: @autoclosure () -> MessageMentions.Query?) -> Bool {
        unmarkText()
        guard let query = query(),
              let start = position(from: beginningOfDocument, offset: query.range.location),
              let end = position(from: start, offset: query.range.length),
              let range = textRange(from: start, to: end) else { return false }
        let mention = "@\(MessageMentions.trimmed(name)) "
        replace(range, withText: mention)
        selectedRange = NSRange(location: query.range.location + (mention as NSString).length, length: 0)
        return true
    }
}

/// A plain text view without its own insets or background.
final class ComposerTextView: UITextView {
    /// A paste is in progress. Pasted text is always meant, even right after sending the same.
    private(set) var isPasting = false

    /// Takes pasted photos, which a plain text view would ignore.
    var onPastePhotos: (([Data?]) -> Void)?
    var pasteboard = UIPasteboard.general

    /// Scrolled or resized.
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }

    var isDictating: Bool { textInputMode?.primaryLanguage == "dictation" }

    init() {
        super.init(frame: .zero, textContainer: nil)
        font = .preferredFont(forTextStyle: .body)
        adjustsFontForContentSizeCategory = true
        textColor = .label
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Offers Paste for a photo too. Looks only at the types, so iOS doesn't ask for permission.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), onPastePhotos != nil,
           PastedPhotos.shouldPaste(itemTypes: pasteboard.types(forItemSet: nil) ?? []) {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if onPastePhotos != nil,
           PastedPhotos.shouldPaste(itemTypes: pasteboard.types(forItemSet: nil) ?? []),
           pastePhotos(from: pasteboard.itemProviders) {
            return
        }
        isPasting = true
        super.paste(sender)
        isPasting = false
    }

    // The system can also hand over what is pasted directly, without `paste(_:)`.

    override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        if onPastePhotos != nil,
           PastedPhotos.shouldPaste(itemTypes: itemProviders.map(\.registeredTypeIdentifiers)) {
            return true
        }
        return super.canPaste(itemProviders)
    }

    override func paste(itemProviders: [NSItemProvider]) {
        if pastePhotos(from: itemProviders) { return }
        super.paste(itemProviders: itemProviders)
    }

    /// False when there is no photo to paste, or when there is text to paste instead.
    private func pastePhotos(from providers: [NSItemProvider]) -> Bool {
        guard let onPastePhotos,
              PastedPhotos.shouldPaste(itemTypes: providers.map(\.registeredTypeIdentifiers)) else {
            return false
        }
        PastedPhotos.load(from: providers, completion: onPastePhotos)
        return true
    }
}

/// Finds and reads the photos in a paste.
enum PastedPhotos {
    /// Same limit as the photo picker.
    static let maxCount = 10

    private static let readableTypes = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// The GIF when an item offers one, since any other type would lose its animation.
    /// Otherwise the first type that `ImageProcessor` can decode.
    static func photoType(in types: [String]) -> String? {
        if types.contains(UTType.gif.identifier) { return UTType.gif.identifier }
        return types.first { readableTypes.contains($0) && UTType($0)?.conforms(to: .image) == true }
    }

    /// Text wins when both are there: copying from a document can add a picture of the text.
    /// A web image's address is a URL, not text, so that still counts as a photo.
    static func shouldPaste(itemTypes: [[String]]) -> Bool {
        let hasText = itemTypes.joined().contains { UTType($0)?.conforms(to: .plainText) == true }
        return !hasText && itemTypes.contains { photoType(in: $0) != nil }
    }

    /// Starts reading right away, while the user's paste still allows it. Calls back on the
    /// main queue with the photos in order, nil for any that couldn't be read.
    static func load(from providers: [NSItemProvider], completion: @escaping ([Data?]) -> Void) {
        let photos = providers
            .compactMap { provider in photoType(in: provider.registeredTypeIdentifiers).map { (provider, $0) } }
            .prefix(maxCount)
        var results = [Data?](repeating: nil, count: photos.count)
        let group = DispatchGroup()
        for (index, photo) in photos.enumerated() {
            group.enter()
            _ = photo.0.loadDataRepresentation(forTypeIdentifier: photo.1) { data, _ in
                DispatchQueue.main.async {
                    results[index] = data
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { completion(results) }
    }
}
