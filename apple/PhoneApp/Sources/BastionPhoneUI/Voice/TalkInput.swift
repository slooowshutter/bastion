import BastionKit
import Foundation
import os

/// One part, or one installation of its microphone tap. Closing it also
/// retires callbacks whose converter was still working during the change.
final class TalkInput: Sendable {
    private struct State {
        var send: (@Sendable (Data) -> Void)?
        var muted = false
        var peak: Float = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    private let metered: Bool

    init(send: (@Sendable (Data) -> Void)?, metered: Bool = false) {
        self.metered = metered
        state = OSAllocatedUnfairLock(initialState: State(send: send))
    }

    /// A shortcut starts the audio session before it has a talk stream.
    /// Until the host resets the stream, discard every sample.
    func connect(_ send: @escaping @Sendable (Data) -> Void) {
        state.withLock { $0.send = send }
    }

    func setMuted(_ muted: Bool) {
        state.withLock {
            $0.muted = muted
            $0.peak = 0
        }
    }

    func close() {
        state.withLock {
            $0.send = nil
            $0.peak = 0
        }
    }

    /// Keep a single number between redraws. A quiet interval starts at zero.
    func takeLevel() -> Float {
        state.withLock { state in
            defer { state.peak = 0 }
            return state.peak
        }
    }

    func chunk(_ pcm: Data) {
        // TalkLink.send only enqueues. Keep the decision and enqueue together
        // so Mute cannot return with a live piece still waiting to be sent.
        state.withLock { state in
            guard let send = state.send else { return }
            send(state.muted ? Data(count: pcm.count) : pcm)
            if metered && !state.muted {
                state.peak = max(state.peak, Dictation.level(of: pcm))
            }
        }
    }
}
