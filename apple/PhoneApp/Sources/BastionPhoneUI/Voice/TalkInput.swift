import Foundation
import os

/// One part, or one installation of its microphone tap. Closing it also
/// retires callbacks whose converter was still working during the change.
final class TalkInput: Sendable {
    private struct State {
        var send: (@Sendable (Data) -> Void)?
        var muted = false
    }

    private let state: OSAllocatedUnfairLock<State>

    init(send: @escaping @Sendable (Data) -> Void) {
        state = OSAllocatedUnfairLock(initialState: State(send: send))
    }

    func setMuted(_ muted: Bool) {
        state.withLock { $0.muted = muted }
    }

    func close() {
        state.withLock { $0.send = nil }
    }

    func chunk(_ pcm: Data) {
        // TalkLink.send only enqueues. Keep the decision and enqueue together
        // so Mute cannot return with a live piece still waiting to be sent.
        state.withLock { state in
            state.send?(state.muted ? Data(count: pcm.count) : pcm)
        }
    }
}
