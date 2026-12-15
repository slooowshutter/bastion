#if os(iOS)
import ActivityKit
import AppIntents
#endif

// Only the state of the microphone belongs on the Lock Screen.
enum VoiceActivityState: String, Codable, Hashable {
    case connecting, listening, muted
}

#if os(iOS)
struct VoiceActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let microphone: VoiceActivityState
    }
}

#if SWIFT_PACKAGE
public struct BastionVoiceIntents: AppIntentsPackage {}
#endif

// The control and the app share the intent. LiveActivityIntent routes the
// press to the app process, where the microphone and the Mac connection live.
@available(iOS 18, *)
struct VoiceButtonIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Bastion Voice"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let openAppWhenRun = false

    @available(iOS 26, *)
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> IntentResultContainer<Never, Never, Never, Never> {
        #if SWIFT_PACKAGE
        try await PhoneRoot.toggleVoiceAgentInBackground()
        return .result()
        #else
        // The widget must never attempt to capture audio itself.
        throw AppIntentError.Unrecoverable.notAllowed
        #endif
    }
}
#endif
