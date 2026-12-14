import AppIntents
import BastionPhoneUI
import UIKit

struct ToggleVoiceAgentIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Voice Agent"
    static let description = IntentDescription("Start a new talk or stop the current one.")

    // Stop can run in the background. Start needs the foreground for the mic.
    @available(iOS 26, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneRoot.toggleVoiceAgent {
            if #available(iOS 26, *) {
                if systemContext.currentMode.canContinueInForeground {
                    try await continueInForeground(alwaysConfirm: false)
                }
            } else if UIApplication.shared.applicationState != .active {
                try await requestToContinueInForeground()
            }
        }
        return .result()
    }
}

@available(iOS, introduced: 17, obsoleted: 26)
extension ToggleVoiceAgentIntent: ForegroundContinuableIntent {}

struct BastionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleVoiceAgentIntent(),
            phrases: ["Toggle voice agent in \(.applicationName)"],
            shortTitle: "Toggle Voice Agent",
            systemImageName: "waveform")
    }
}
