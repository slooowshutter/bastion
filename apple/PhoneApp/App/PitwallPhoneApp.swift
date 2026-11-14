import PitwallPhoneUI
import SwiftUI

/// The program of the iPhone app. Everything it shows is in `PitwallPhoneUI`.
@main
struct PitwallPhoneApp: App {
    var body: some Scene {
        WindowGroup {
            PhoneRoot(arguments: CommandLine.arguments)
        }
    }
}
