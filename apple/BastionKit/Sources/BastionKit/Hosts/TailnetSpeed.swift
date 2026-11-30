import Foundation

// Part 20 (CONTRACTS-8.md 20.4). What a page holds of one server Mac's
// tailnet, and the order of its tests: the host runs one test at a time, so
// a page sends the next `test_link` when the last one ends. The Mac's
// Settings → Network and the iPhone's Network sheet both keep one per host,
// and say its numbers with `TailnetWords`.

/// One server Mac's tailnet as a page holds it.
public struct TailnetSpeed: Equatable, Sendable {
    public var tailnet: BNTailnet?
    /// Why the last read failed; nil: it did not.
    public var error: String?
    public var reading = false
    /// The address whose test runs now.
    public var testing: String?
    /// The addresses that wait for their test, in order.
    public var queue: [String] = []
    /// Why the last `test_link` of an address failed as a command (a test's own words are its note).
    public var failures: [String: String] = [:]

    public init() {}

    /// A test runs or waits.
    public var isTesting: Bool { testing != nil || !queue.isEmpty }

    /// The device of `address` as the list has it.
    public func device(_ address: String) -> BNTailnetDevice? {
        tailnet?.devices.first { $0.address == address }
    }

    /// `address` waits for its test, unless it runs or waits already.
    public mutating func ask(_ address: String) {
        guard testing != address, !queue.contains(address) else { return }
        queue.append(address)
        failures[address] = nil
    }

    /// Every online device of the list, in its order.
    public mutating func askAll() {
        for device in tailnet?.devices ?? [] where device.online { ask(device.address) }
    }

    /// The tests that wait are dropped; the one that runs on the host ends there.
    public mutating func stop() {
        queue.removeAll()
    }

    /// The address to send now, which then runs; nil while a test runs or when none waits.
    public mutating func next() -> String? {
        guard testing == nil, !queue.isEmpty else { return nil }
        let address = queue.removeFirst()
        testing = address
        return address
    }

    /// The test of `address` ended with `test`, or failed as a command with `failure`. True: the run is over, and
    /// the list is read again (its apps and paths may have changed while it ran).
    public mutating func ended(_ address: String, test: BNLinkTest?, failure: String?) -> Bool {
        if testing == address { testing = nil }
        if let test, let index = tailnet?.devices.firstIndex(where: { $0.address == test.address }) {
            tailnet?.devices[index].last = test
        }
        failures[address] = failure
        return queue.isEmpty
    }
}

/// How a page says a device of the tailnet and its numbers.
public enum TailnetWords {
    /// What a device is, from its system as Tailscale says it.
    public enum Kind: Equatable, Sendable {
        case phone, computer, server, other
    }

    public static func kind(os: String) -> Kind {
        switch os.lowercased() {
        case "ios", "android": .phone
        case "macos", "windows": .computer
        case "linux", "freebsd", "openbsd": .server
        default: .other
        }
    }

    /// "245 Mbit/s", "38.2 Mbit/s", "1.2 Gbit/s", "850 kbit/s"; nil for 0 (not measured).
    public static func speed(_ bitsPerSecond: UInt64) -> String? {
        guard bitsPerSecond > 0 else { return nil }
        let mbit = Double(bitsPerSecond) / 1_000_000
        if mbit >= 1000 { return String(format: "%.1f Gbit/s", mbit / 1000) }
        if mbit >= 100 { return String(format: "%.0f Mbit/s", mbit) }
        if mbit >= 1 { return String(format: "%.1f Mbit/s", mbit) }
        return String(format: "%.0f kbit/s", max(1, mbit * 1000))
    }

    /// "8 ms"; nil for 0 (no pong).
    public static func ping(_ ms: UInt32) -> String? {
        ms > 0 ? "\(ms) ms" : nil
    }

    /// "Direct", "Relay · par", or nil when the path is not known.
    public static func path(_ path: BNLinkPath, relay: String) -> String? {
        switch path {
        case .direct: "Direct"
        case .relay: relay.isEmpty ? "Relay" : "Relay · \(relay)"
        default: nil
        }
    }

    /// The path of the last test, else the list's: a test finds it when the list does not know it.
    public static func shownPath(_ device: BNTailnetDevice) -> (path: BNLinkPath, relay: String) {
        guard device.hasLast, device.last.path != .unspecified else { return (device.path, device.relay) }
        return (device.last.path, device.last.relay)
    }

    /// What a path means, for its help.
    public static func pathHelp(_ path: BNLinkPath, relay: String) -> String {
        switch path {
        case .direct: "The packets go straight between the two devices."
        case .relay:
            relay == "peer relay"
                ? "The packets go through another device of the tailnet: slower than direct."
                : "The packets go through a relay server of Tailscale\(relay.isEmpty ? "" : " (\(relay))"): slower than direct."
        default: "Tailscale does not know the path until something is sent. A test finds it."
        }
    }

    /// "Open", "Closed" or "Offline": whether Bastion runs on the device now.
    public static func app(_ device: BNTailnetDevice) -> String {
        guard device.online else { return "Offline" }
        return device.apps.isEmpty ? "Closed" : "Open"
    }

    /// "Tested just now", "Tested 4 min ago", "Tested 2 h ago", "Tested 3 days ago".
    public static func tested(_ ms: UInt64, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince1970 - Double(ms) / 1000)
        switch seconds {
        case ..<60: return "Tested just now"
        case ..<3600: return "Tested \(Int(seconds / 60)) min ago"
        case ..<86_400: return "Tested \(Int(seconds / 3600)) h ago"
        default:
            let days = Int(seconds / 86_400)
            return "Tested \(days) day\(days == 1 ? "" : "s") ago"
        }
    }

    /// The last test's note, when it says a problem the row does not: an offline row says so already.
    public static func note(_ device: BNTailnetDevice) -> String? {
        guard device.online, device.hasLast, !device.last.note.isEmpty else { return nil }
        return device.last.note
    }
}
