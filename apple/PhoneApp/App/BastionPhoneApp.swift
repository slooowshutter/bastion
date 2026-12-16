import BastionPhoneUI
import SwiftUI
import UIKit

/// The program of the iPhone app. Everything it shows is in `BastionPhoneUI`:
/// this file only hosts `PhoneRoot` (CONTRACTS-7.md 9.3), which holds the URL
/// scheme `bastion` (`onOpenURL`) and the scene phase. With no argument the
/// app starts live; `--fixture` shows the sample data.
///
/// The Simulator tests of card A718: the UI tests are in `UITests/` (target
/// `BastionPhoneUITests`, class `A718SimTests`), the hosted tests that need
/// the real Keychain in `SimTests/` (target `BastionPhoneSimTests`).
@main
struct BastionPhoneApp: App {
    @UIApplicationDelegateAdaptor(BastionAppDelegate.self) private var delegate

    init() {
        // Card A710: the model and the one delegate of notifications exist
        // before the launch finishes, also when iOS starts the app for an action.
        PhoneRoot.launchAtStart(arguments: CommandLine.arguments)
        StopVoiceActivityIntent.stop = PhoneRoot.stopVoiceActivity
        if #available(iOS 18, *) {
            VoiceButtonIntent.toggle = PhoneRoot.toggleVoiceAgentInBackground
        }
    }

    var body: some Scene {
        WindowGroup {
            PhoneRoot(arguments: CommandLine.arguments)
        }
    }
}

/// Hands the push token of iOS, and its failure, to the app (card A719).
/// iOS asks for it only when `BastionPush` is on (7.3).
final class BastionAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PhoneRoot.pushTokenArrived(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        PhoneRoot.pushRegistrationFailed(error)
    }
}
