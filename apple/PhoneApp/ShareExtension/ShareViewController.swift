import PitwallPhoneUI
import UIKit

/// The principal class of the share extension (CONTRACTS-15.md 5.1). The
/// card and everything it does live in `PitwallPhoneUI`, so this class only
/// hosts what `ShareExtensionEntry` gives for the request of the extension.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        // A swipe down would lose a note that the owner typed: Cancel is the way out.
        isModalInPresentation = true
        let card = ShareExtensionEntry.controller(for: extensionContext)
        addChild(card)
        card.view.frame = view.bounds
        card.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(card.view)
        card.didMove(toParent: self)
    }
}
