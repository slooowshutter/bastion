#if os(iOS)
import ActivityKit
import AVFAudio

extension PhoneRoot {
    private static var currentVoiceActivity: (id: String, stop: @MainActor () -> Void)?

    public static func stopVoiceActivity(id: String) async {
        if let current = currentVoiceActivity, current.id == id {
            current.stop()
        } else {
            // A card can outlive the app process that made it.
            await updateVoiceActivity(id: id, state: nil)
        }
    }

    static func beginVoiceActivity(stop: @escaping @MainActor () -> Void) throws -> VoiceTalk.ActivityUpdate {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: break
        case .denied: throw VoiceShortcutError(VoiceTalk.microphoneDenied)
        default: throw VoiceShortcutError("Open Bastion and start a talk once to allow microphone access.")
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw VoiceShortcutError("Turn on Live Activities for Bastion in Settings to use the voice shortcut.")
        }

        // A killed process cannot finish its indicator. Only one talk can run.
        for id in Activity<VoiceActivityAttributes>.activities.map(\.id) {
            Task { await updateVoiceActivity(id: id, state: nil) }
        }
        let activity = try Activity.request(
            attributes: VoiceActivityAttributes(),
            content: ActivityContent(state: .init(microphone: .connecting), staleDate: nil), pushType: nil)
        let monitor = Task {
            for await state in activity.activityStateUpdates {
                if state == .dismissed || state == .ended {
                    stop()
                    return
                }
            }
        }
        let id = activity.id
        currentVoiceActivity = (id, stop)
        let (updates, send) = AsyncStream.makeStream(of: VoiceActivityState.self)
        Task {
            for await state in updates {
                await updateVoiceActivity(id: id, state: state)
            }
            await updateVoiceActivity(id: id, state: nil)
        }
        return { state in
            if let state { send.yield(state) }
            else {
                if currentVoiceActivity?.id == id { currentVoiceActivity = nil }
                monitor.cancel()
                send.finish()
            }
        }
    }

    // ActivityKit's async methods run outside the main actor. Only pass the ID.
    nonisolated private static func updateVoiceActivity(id: String, state: VoiceActivityState?) async {
        guard let activity = Activity<VoiceActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        if let state {
            await activity.update(ActivityContent(state: .init(microphone: state), staleDate: nil))
        } else {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#endif
