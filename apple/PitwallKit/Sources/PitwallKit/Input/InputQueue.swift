import Foundation

// Card A6. The input path of one terminal. CONTRACTS.md section 12.

/// The bytes of keys that the terminal view does not make itself.
public enum SpecialKeys {
    /// Shift+Enter and Option+Enter: `ESC CR`.
    public static let shiftEnter = Data([0x1b, 0x0d])
}

/// What `InputQueue.drain` gives.
public struct DrainedInput: Equatable, Sendable {
    /// Payloads for terminal frames with `flagInput`, in order, each of 1 to
    /// `Limits.maxTerminalPayload` bytes.
    public var payloads: [Data]
    /// Entries that were dropped because they waited longer than the limit.
    public var droppedOld: Int

    public init(payloads: [Data], droppedOld: Int) {
        self.payloads = payloads
        self.droppedOld = droppedOld
    }
}

/// Input of one terminal that waits for a stream that is `current`.
///
/// One entry is one call of `enqueue`: one key, or one paste. `now` is a
/// clock in seconds that never goes back, for example the uptime. The queue
/// has no clock of its own, so tests are exact.
public struct InputQueue: Sendable {
    private struct Entry: Sendable {
        var bytes: Data
        var enqueuedAt: TimeInterval
    }

    private var entries: [Entry] = []
    private let maxAge: TimeInterval

    /// `maxAge` is `Limits.inputMaxAge` in the app.
    public init(maxAge: TimeInterval = Limits.inputMaxAge) {
        self.maxAge = maxAge
    }

    /// True when nothing waits.
    public var isEmpty: Bool {
        entries.isEmpty
    }

    /// Adds input that was typed at `now`. Empty `bytes` add nothing.
    public mutating func enqueue(_ bytes: Data, now: TimeInterval) {
        guard !bytes.isEmpty else { return }
        entries.append(Entry(bytes: bytes, enqueuedAt: now))
    }

    /// The stream is `current` and the transport can send. Entries that
    /// waited longer than `maxAge` are dropped and counted. An entry that
    /// waited exactly `maxAge` is sent. The rest leaves the queue, in order,
    /// cut into payloads of at most `Limits.maxTerminalPayload` bytes. What
    /// this call returns is never returned again.
    public mutating func drain(now: TimeInterval) -> DrainedInput {
        var droppedOld = 0
        var kept: [Data] = []
        for entry in entries {
            if now - entry.enqueuedAt > maxAge {
                droppedOld += 1
            } else {
                kept.append(entry.bytes)
            }
        }
        entries.removeAll()

        let joined = kept.reduce(Data(), +)
        var payloads: [Data] = []
        var start = joined.startIndex
        while start < joined.endIndex {
            let end = joined.index(start, offsetBy: Limits.maxTerminalPayload, limitedBy: joined.endIndex) ?? joined.endIndex
            payloads.append(Data(joined[start..<end]))
            start = end
        }
        return DrainedInput(payloads: payloads, droppedOld: droppedOld)
    }

    /// The epoch of the terminal changed. Every entry is dropped. Returns
    /// how many.
    public mutating func dropAll() -> Int {
        let count = entries.count
        entries.removeAll()
        return count
    }

    /// The text of the notice for `count` dropped entries, or `nil` for 0.
    /// One entry: "1 key was not sent, because it waited too long." More:
    /// "5 keys were not sent, because they waited too long."
    public static func notice(droppedOld count: Int) -> String? {
        switch count {
        case 0:
            return nil
        case 1:
            return "1 key was not sent, because it waited too long."
        default:
            return "\(count) keys were not sent, because they waited too long."
        }
    }
}
