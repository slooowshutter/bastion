import Foundation
import os

extension AsyncStream where Element: Sendable {
    /// The same elements, in the same order, in arrays: each array holds
    /// everything that arrived since the reader took the last one.
    ///
    /// Why: a `for await` on the main actor takes one element per run-loop
    /// pass, with a screen update between two. A chat replay of 3,000 events
    /// then costs 3,000 renders. With this, a reader that is busy for 50 ms
    /// gets everything of those 50 ms in its next array, and renders once.
    /// An element is never held back: an idle reader gets it at once.
    public func batches() -> AsyncStream<[Element]> {
        let waiting = OSAllocatedUnfairLock(initialState: [Element]())
        // One pending wake-up is enough: the reader takes the whole array.
        let (wakes, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Not on the reader's actor: it fills `waiting` while the reader works.
        let pump = Task.detached {
            for await element in self {
                waiting.withLock { $0.append(element) }
                wake.yield()
            }
            wake.finish()
        }
        let iterator = WakeIterator(wakes.makeAsyncIterator())
        return AsyncStream<[Element]>(
            unfolding: {
                while await iterator.next() {
                    let taken = waiting.withLock { taken in
                        defer { taken.removeAll() }
                        return taken
                    }
                    if !taken.isEmpty { return taken }
                }
                // The source ended: what is left, then the end.
                let rest = waiting.withLock { rest in
                    defer { rest.removeAll() }
                    return rest
                }
                return rest.isEmpty ? nil : rest
            },
            onCancel: { pump.cancel() })
    }
}

/// The iterator of the wake-ups. `AsyncStream(unfolding:)` takes a Sendable
/// closure; it calls it from one reader at a time, so the iterator is used
/// from one task at a time.
private final class WakeIterator: @unchecked Sendable {
    private var base: AsyncStream<Void>.Iterator

    init(_ base: AsyncStream<Void>.Iterator) {
        self.base = base
    }

    func next() async -> Bool {
        await base.next() != nil
    }
}
