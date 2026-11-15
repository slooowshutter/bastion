import PitwallKit
import SwiftUI

#if os(iOS)
import AVFoundation
import UIKit
#endif

// Card A709. The pairing screens of the phone (CONTRACTS-7.md 5.2, 5.3), in
// the look of the three screens of card A701 (`PhoneTheme`): the first
// screen, the typed fields, the link screen, the scanner, "Connecting to
// <name>…", "Click Allow on your Mac.", "Pair again", and the rows 1 to 14
// and 16 to 18. Every text comes from `PairingTexts`.

/// The pairing screens, drawn from `flow`. `PhoneRoot` (card A708) shows it
/// when there is no host record, for a link that opens the app, and for
/// "Pair again". Each button calls the function of `PairingFlow` that holds
/// its rule; the view holds no rule of its own. Simulator tests of card
/// A718: `a718_simAsksWithLink`, `a718_simTypesCode`, `a718_simWaitsForAllow`,
/// `a718_simPairingCancelGoesBack`.
struct PairingScreen: View {
    let flow: PairingFlow

    // `Text` until the card draws it (`some View` then): SwiftUI refuses
    // a view whose body has the type `Never`, before the body runs.
    var body: Text {
        Self.notDrawn()
    }

    private static func notDrawn() -> Text {
        notBuilt("A709")
    }
}

#if os(iOS)
/// The camera of 5.2 step 2 (`AVCaptureMetadataOutput` for QR codes). Each
/// code that reads as a URL goes to `onCode` (`PairingFlow.scanned`); the
/// scanner never starts a request by itself. Only on iOS: macOS has no
/// scanner, and its tests give `CameraAccess` by hand.
struct PairingScanner: UIViewControllerRepresentable {
    var onCode: @MainActor (URL) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        notBuilt("A709")
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    /// What the camera allows now: `AVCaptureDevice.authorizationStatus(for: .video)`
    /// and whether a camera exists.
    @MainActor
    static func access() -> CameraAccess {
        notBuilt("A709")
    }
}
#endif
