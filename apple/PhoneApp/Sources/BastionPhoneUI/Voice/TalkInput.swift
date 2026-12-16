import BastionKit
import Darwin
import Foundation
import os

/// One part, or one installation of its microphone tap. Closing it also
/// retires callbacks whose converter was still working during the change.
final class TalkInput: Sendable {
    private struct State {
        var send: (@Sendable (Data) -> Void)?
        var connectedAt: UInt64?
        var opening: AsyncStream<Data>.Continuation?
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
    func connect(
        _ send: @escaping @Sendable (Data) -> Void, at time: UInt64 = mach_absolute_time(),
        opening: AsyncStream<Data>.Continuation? = nil
    ) {
        state.withLock {
            $0.connectedAt = time
            $0.send = send
            $0.opening = opening
        }
    }

    // Keep setup audio out of the converter, including the buffer that
    // straddles connection. Some routes deliver only sample timestamps.
    func canConvert(hostTime: UInt64?) -> Bool {
        state.withLock { state in
            guard state.send != nil else { return false }
            guard let start = state.connectedAt else { return true }
            if let hostTime { return hostTime >= start }
            state.connectedAt = nil
            return false
        }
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
            $0.opening?.finish()
            $0.opening = nil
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
            if !state.muted, case .terminated = state.opening?.yield(pcm) { state.opening = nil }
            if metered && !state.muted {
                state.peak = max(state.peak, Dictation.level(of: pcm))
            }
        }
    }
}
