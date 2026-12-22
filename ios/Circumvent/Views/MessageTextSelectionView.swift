import SwiftUI
import UIKit

/// "Select Text" from a message's long-press menu: the message in a sheet with the iOS
/// selection handles, so part of it can be copied.
struct MessageTextSelectionView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Read-only `UITextView`. SwiftUI's `.textSelection(.enabled)` can only copy the whole
/// text on iOS; this one selects any range and shows the system edit menu.
private struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = SelectAllOnAppearTextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 32, right: 16)
        view.alwaysBounceVertical = true
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        // Setting the text drops the selection, so only do it for a real change.
        if view.text != text { view.text = text }
    }
}

/// Starts with everything selected, so the handles are there to drag right away.
private final class SelectAllOnAppearTextView: UITextView {
    private var didSelect = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !didSelect else { return }
        didSelect = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.becomeFirstResponder()
            self.selectedRange = NSRange(location: 0, length: (self.text as NSString).length)
        }
    }
}
