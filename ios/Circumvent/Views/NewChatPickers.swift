import ContactsUI
import MessageUI
import SwiftUI

/// Shows the system contact picker, where several people can be chosen at once. The picker runs outside
/// the app, so it needs no Contacts permission and we only ever see the contacts that were picked.
///
/// It is presented with UIKit: inside a SwiftUI sheet, the picker's own dismissal also closes the
/// sheet it was opened from.
@MainActor
final class ContactPicker: NSObject, @preconcurrency CNContactPickerDelegate {
    private var onPick: (([ContactPick]) -> Void)?

    func present(onPick: @escaping ([ContactPick]) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard var presenter = scene?.keyWindow?.rootViewController else { return }
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        // A second quick tap must not stack another picker.
        guard !(presenter is CNContactPickerViewController) else { return }

        self.onPick = onPick
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        presenter.present(picker, animated: true)
    }

    // Implementing the plural form is what turns on multiple selection.
    func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
        let picks = contacts.map(ContactPick.init(contact:))
        onPick?(picks)
        onPick = nil
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        onPick = nil
    }
}

extension ContactPick {
    init(contact: CNContact) {
        let mobileLabels: Set<String> = [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone]
        let isMobile = { (number: CNLabeledValue<CNPhoneNumber>) in
            number.label.map(mobileLabels.contains) ?? false
        }
        let numbers = contact.phoneNumbers.filter(isMobile) + contact.phoneNumbers.filter { !isMobile($0) }
        // Formatting a contact that lacks the name fields raises an exception.
        let hasName = contact.areKeysAvailable([CNContactFormatter.descriptorForRequiredKeys(for: .fullName)])
        let name = hasName ? CNContactFormatter.string(from: contact, style: .fullName) : nil
        self.init(
            name: name ?? numbers.first?.value.stringValue ?? "this contact",
            numbers: numbers.map(\.value.stringValue)
        )
    }
}

/// The system Messages screen with the invitation filled in. The person still taps Send themselves.
struct InviteMessageComposer: UIViewControllerRepresentable {
    let invitee: Invitee
    let onFinish: (_ sent: Bool) -> Void

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let composer = MFMessageComposeViewController()
        composer.recipients = [invitee.e164]
        composer.body = InviteMessage.text()
        composer.messageComposeDelegate = context.coordinator
        return composer
    }

    func updateUIViewController(_ uiViewController: MFMessageComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        private let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }

        func messageComposeViewController(
            _ controller: MFMessageComposeViewController,
            didFinishWith result: MessageComposeResult
        ) {
            onFinish(result == .sent)
        }
    }
}
