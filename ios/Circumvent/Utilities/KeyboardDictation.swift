import UIKit

/// The text field that currently has the keyboard, for ending dictation on send.
@MainActor
enum KeyboardDictation {
    /// Ends a running dictation so its text is final before the message is read and sent,
    /// and keeps the keyboard up. Does nothing for normal typing.
    /// - Returns: Whether dictation was running.
    static func endIfActive() -> Bool {
        guard let field = UIResponder.currentFirstResponder,
              field.textInputMode?.primaryLanguage == "dictation" else { return false }
        field.resignFirstResponder()
        field.becomeFirstResponder()
        return true
    }
}

private extension UIResponder {
    private static weak var found: UIResponder?

    /// An action sent to nil goes to the first responder.
    static var currentFirstResponder: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(captureFirstResponder), to: nil, from: nil, for: nil)
        return found
    }

    @objc func captureFirstResponder() {
        UIResponder.found = self
    }
}
