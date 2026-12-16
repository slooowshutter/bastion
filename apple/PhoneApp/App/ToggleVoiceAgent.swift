import AppIntents
import BastionPhoneUI
import UIKit

struct ToggleVoiceAgentIntent: LiveActivityIntent, AudioPlaybackIntent {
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
            let _: Void = try await LegacyVoiceAgentIntent()(donate: false)
        }
        return .result()
    }
}

@available(iOS 18, *)
extension ToggleVoiceAgentIntent: AudioRecordingIntent {}

// Xcode puts a conditional foreground conformance in the shortcut metadata
// on every iOS version. Only the iOS 17 fallback can ask to open the app.
@available(iOS, introduced: 17, obsoleted: 18)
private struct LegacyVoiceAgentIntent: ForegroundContinuableIntent {
    static let title: LocalizedStringResource = "Toggle Voice Agent"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> IntentResultContainer<Never, Never, Never, Never> {
        try await PhoneRoot.toggleVoiceAgent {
            if UIApplication.shared.applicationState != .active {
                try await requestToContinueInForeground()
            }
        }
        return .result()
    }
}

struct BastionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleVoiceAgentIntent(),
            phrases: ["Toggle voice agent in \(.applicationName)"],
            shortTitle: "Toggle Voice Agent",
            systemImageName: "waveform")
    }
}
