#if os(iOS)
import PitwallKit
import UIKit

// Card A1502 (CONTRACTS-15.md 5.1). The one door of the share extension: its
// principal class (`apple/PhoneApp/ShareExtension/`) hosts what this gives.

public enum ShareExtensionEntry {
    /// The card of 5.2 for the items of `context`, in a hosting controller.
    /// Cancel and the end of a save complete or cancel `context`'s request.
    @MainActor public static func controller(for context: NSExtensionContext?) -> UIViewController {
        notBuilt("A1502")
    }
}
#endif
