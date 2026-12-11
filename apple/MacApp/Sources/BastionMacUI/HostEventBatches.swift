import BastionKit
import os

/// The events of a connection (`Connection.events`) in arrays, as
/// `AsyncStream.batches()` gives them, so that the app draws the window once
/// for each array, not once for each message of the `host` stream.
///
/// Not `batches()` alone: it asks for every event at once, and the connection
/// counts the bytes of a terminal output as taken when its reader asks for
/// the event after it. Above `Limits.clientOutputHeldBytes` not taken it stops
/// reading its socket (CONTRACTS.md section 12), and `batches()` would hold
/// any amount in its array. So an array ends at a terminal output, and the
/// event after it is asked for once the app handled that array (`handled`).
/// Terminal output still comes in its order, with no wait: the next array is
/// asked for as soon as the app is done with this one.
final class HostEventBatches: Sendable {
    let batches: AsyncStream<[ConnectionEvent]>
    private let gate: OutputGate

    init(_ events: AsyncStream<ConnectionEvent>) {
        let gate = OutputGate(events)
        self.gate = gate
        batches = AsyncStream { await gate.next() }.batches()
    }

    /// The app handled `batch`: when it ends with a terminal output, the
    /// event after it may be asked for now.
    func handled(_ batch: [ConnectionEvent]) {
        if case .terminalOutput? = batch.last { gate.open() }
    }
}

/// Asks the connection for its events one at a time, and waits after a
/// terminal output until it is opened.
///
/// Unchecked: `iterator` is used by the one task that reads `batches()`'s
/// source, one call after the other. The lock guards the rest.
private final class OutputGate: @unchecked Sendable {
    private struct State {
        var closed = false
        var waiter: CheckedContinuation<Void, Never>?
    }

    private var iterator: AsyncStream<ConnectionEvent>.Iterator
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(_ events: AsyncStream<ConnectionEvent>) {
        iterator = events.makeAsyncIterator()
    }

    func next() async -> ConnectionEvent? {
        // A reader that stops cancels this task: the gate lets it end.
        await withTaskCancellationHandler {
            await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                let wait = state.withLock { state -> Bool in
                    guard state.closed else { return false }
                    state.waiter = waiter
                    return true
                }
                if !wait { waiter.resume() }
            }
        } onCancel: {
            open()
        }
        let event = await iterator.next()
        if case .terminalOutput? = event { state.withLock { $0.closed = true } }
        return event
    }

    func open() {
        state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.closed = false
            defer { state.waiter = nil }
            return state.waiter
        }?.resume()
    }
}
