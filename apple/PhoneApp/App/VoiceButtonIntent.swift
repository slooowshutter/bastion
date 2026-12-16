import AppIntents
import Foundation

// Compile the same action directly into the app and the control. iOS needs
// the app's registration to run this in the process that owns the talk.
@available(iOS 18, *)
struct VoiceButtonIntent: AudioRecordingIntent, AudioPlaybackIntent, LiveActivityIntent {
    @MainActor static var toggle: (@MainActor () async throws -> Void)?

    static let title: LocalizedStringResource = "Bastion Voice"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let openAppWhenRun = false

    @available(iOS 26, *)
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let toggle = Self.toggle else { throw VoiceAppUnavailable() }
        try await toggle()
        return .result()
    }
}

// A late tap on an old card must never toggle the microphone back on.
struct StopVoiceActivityIntent: LiveActivityIntent {
    @MainActor static var stop: (@MainActor (String) async -> Void)?

    static let title: LocalizedStringResource = "Stop Bastion Voice"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let openAppWhenRun = false

    @available(iOS 26, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Voice activity") var activityID: String

    init() {}

    init(activityID: String) {
        self.activityID = activityID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let stop = Self.stop else { throw VoiceAppUnavailable() }
        await stop(activityID)
        return .result()
    }
}

private struct VoiceAppUnavailable: LocalizedError, CustomLocalizedStringResourceConvertible {
    let localizedStringResource: LocalizedStringResource = "The voice control couldn’t reach the Bastion app."
    var errorDescription: String? { String(localized: localizedStringResource) }
}
