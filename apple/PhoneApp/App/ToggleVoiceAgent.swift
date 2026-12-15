import AppIntents
import BastionPhoneUI
import UIKit

struct BastionIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [BastionVoiceIntents.self] }
}

struct ToggleVoiceAgentIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Toggle Voice Agent"
    static let description = IntentDescription("Start a new talk or stop the current one.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let openAppWhenRun = false

    @available(iOS 26, *)
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult {
        if #available(iOS 18, *) {
            try await PhoneRoot.toggleVoiceAgentInBackground()
        } else {
            try await PhoneRoot.toggleVoiceAgent {
                if UIApplication.shared.applicationState != .active {
                    try await requestToContinueInForeground()
                }
            }
        }
        return .result()
    }
}

@available(iOS 18, *)
extension ToggleVoiceAgentIntent: AudioRecordingIntent {}

@available(iOS, introduced: 17, obsoleted: 18)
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
