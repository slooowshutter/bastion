#if os(iOS)
import ActivityKit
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
#endif
