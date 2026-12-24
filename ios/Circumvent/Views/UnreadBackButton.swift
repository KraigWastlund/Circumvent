import SwiftUI

/// Shows on an open chat's back button how many other chats have unread messages. Goes behind
/// the thread. Its own view, so a change in another chat doesn't update the whole thread.
struct OtherUnreadOnBackButton: View {
    @Environment(AppSession.self) private var appSession
    let chatId: String

    var body: some View {
        BackButtonCount(count: ReadReceiptLogic.otherUnreadCount(
            chats: appSession.chatList,
            openChatId: chatId,
            currentUid: appSession.auth.userId ?? ""
        ))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Puts a number next to the arrow of the system back button. SwiftUI can only do that with a
/// custom button, which would turn off swiping back.
struct BackButtonCount: UIViewControllerRepresentable {
    let count: Int

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.count = count
    }

    final class Controller: UIViewController {
        var count = 0 {
            didSet { if count != oldValue { apply() } }
        }

        override func loadView() {
            view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        private func apply() {
            guard let item = previousItem else { return }
            guard count > 0 else {
                // Back to the system's own button.
                if item.backBarButtonItem != nil { item.backBarButtonItem = nil }
                return
            }
            let title = count.formatted()
            guard item.backBarButtonItem?.title != title else { return }
            let button = UIBarButtonItem(title: title, style: .plain, target: nil, action: nil)
            button.accessibilityLabel = ReadReceiptLogic.backButtonLabel(otherUnread: count)
            item.backBarButtonItem = button
        }

        /// The screen the back button leads to, which is the one that decides its label. In a
        /// narrow iPad window the chat's own navigation controller is inside the list's.
        private var previousItem: UINavigationItem? {
            var child: UIViewController = self
            while let parent = child.parent {
                if let navigation = parent as? UINavigationController,
                   let index = navigation.viewControllers.firstIndex(of: child), index > 0 {
                    return navigation.viewControllers[index - 1].navigationItem
                }
                child = parent
            }
            return nil
        }
    }
}
