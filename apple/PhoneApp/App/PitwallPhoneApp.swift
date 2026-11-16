import PitwallPhoneUI
import SwiftUI

/// The program of the iPhone app. Everything it shows is in `PitwallPhoneUI`:
/// this file only hosts `PhoneRoot` (CONTRACTS-7.md 9.3), which holds the URL
/// scheme `pitwall` (`onOpenURL`) and the scene phase. With no argument the
/// app starts live; `--fixture` shows the sample data.
///
/// Card A718 owns `App/`, `project.yml`, `Info.plist` and the Simulator tests.
/// Its tests go into the two folders that `project.yml` already has, whatever
/// 9.3 says about a new target: the UI tests in `UITests/` (target
/// `PitwallPhoneUITests`) and the hosted tests that need the real Keychain in
/// `SimTests/` (target `PitwallPhoneSimTests`), each named `a718_sim…`.
@main
struct PitwallPhoneApp: App {
    init() {
        // Card A710: the model and the one delegate of notifications exist
        // before the launch finishes, also when iOS starts the app for an action.
        PhoneRoot.launchAtStart(arguments: CommandLine.arguments)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRoot(arguments: CommandLine.arguments)
        }
    }
}
