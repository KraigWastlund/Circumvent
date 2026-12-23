import SwiftUI
import UIKit

/// Entry point of the share sheet's Yak Yak button.
final class ShareViewController: UIViewController {
    private var model: ShareModel?

    override func viewDidLoad() {
        super.viewDidLoad()
        let items = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }
        let model = ShareModel(items: items) { [weak self] outcome in
            switch outcome {
            case .sent:
                self?.extensionContext?.completeRequest(returningItems: nil)
            case .cancelled:
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            }
        } onBusyChange: { [weak self] isBusy in
            // No swiping the sheet away in the middle of a send; Cancel still works.
            self?.isModalInPresentation = isBusy
        }
        self.model = model

        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        model.start()
    }
}
