import Foundation

/// Which chat is open in the iPad layout (chat list beside the chat).
enum ChatSplitNavigation {
    /// In a narrow window the two columns collapse into one, and going back to the list
    /// closes the chat. In a wide window both columns show, so the chat stays open.
    static func selection(afterShowingList current: String?, isNarrow: Bool) -> String? {
        isNarrow ? nil : current
    }

    /// Closes the open chat when it leaves the list (you left the group). A chat that isn't
    /// in the list yet (just created, or opened from a notification) stays open.
    static func selection(_ current: String?, afterListChangedFrom old: [String], to new: [String]) -> String? {
        guard let current, old.contains(current), !new.contains(current) else { return current }
        return nil
    }
}
