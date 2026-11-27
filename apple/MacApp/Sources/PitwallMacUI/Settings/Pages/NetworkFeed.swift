import Foundation
import PitwallKit
import os

// Part 20 (CONTRACTS-8.md 20.4). What the Network page reads of each server
// Mac and asks of it: `read_tailnet` when the page shows and when the host
// connects, and `test_link` for one device or for every online device, one
// after the other (the host runs one test at a time). A test's answer goes
// to the device of its host and address, also when the page went away.

private let networkLogger = Logger(subsystem: "pitwall", category: "settings.network")

/// One server Mac's tailnet as the page holds it.
struct NetworkHostState: Equatable {
    var tailnet: PWTailnet?
    /// Why the last read failed; nil: it did not.
    var error: String?
    var reading = false
    /// The address whose test runs now.
    var testing: String?
    /// The addresses that wait for their test, in order ("Test all").
    var queue: [String] = []
    /// Why the last `test_link` of an address failed as a command (not the link: a test's own words are its note).
    var failures: [String: String] = [:]

    /// A test runs or waits.
    var isTesting: Bool { testing != nil || !queue.isEmpty }

    /// The device of `address` as the list has it.
    func device(_ address: String) -> PWTailnetDevice? {
        tailnet?.devices.first { $0.address == address }
    }
}

@MainActor
final class NetworkFeed: ObservableObject {
    typealias Send = FilesSource.Send

    @Published private(set) var states: [String: NetworkHostState] = [:]

    private let send: Send
    /// Whether each host was ready at the last look.
    private var ready: [String: Bool] = [:]
    private var watchers = 0
    private weak var app: AppModel?
    private static var feeds: [ObjectIdentifier: NetworkFeed] = [:]

    init(send: @escaping Send) {
        self.send = send
    }

    /// The feed of `app`, made at the first ask: its commands go through the app's connections.
    static func of(_ app: AppModel) -> NetworkFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = NetworkFeed(send: { [weak app] hostID, command, done in
            DashboardCommands.send(command, on: app?.work.connection(hostID), done: done)
        })
        feed.app = app
        feeds[ObjectIdentifier(app)] = feed
        // After the app's other followers, as `MachinesHealthFeed` chains its own.
        let previous = app.onChange
        app.onChange = { [weak feed, weak app] in
            previous?()
            guard let feed, let app, feed.isWatched else { return }
            feed.follow(app.machineFacts)
        }
        return feed
    }

    /// The pictures' feed: these states, and nothing sent.
    static func sample(_ states: [String: NetworkHostState]) -> NetworkFeed {
        let feed = NetworkFeed(send: { _, _, _ in })
        feed.states = states
        return feed
    }

    var isWatched: Bool { watchers > 0 }

    func state(_ hostID: String) -> NetworkHostState {
        states[hostID] ?? NetworkHostState()
    }

    /// The page comes (`true`: each ready host is read now) or goes.
    func watch(_ shows: Bool) {
        watchers = max(0, watchers + (shows ? 1 : -1))
        guard shows, let app else { return }
        follow(app.machineFacts)
        for (hostID, isReady) in ready where isReady { read(hostID) }
    }

    /// The server Macs as they are now: one that went away is dropped, one that answers again is read.
    func follow(_ facts: [AppModel.MachineFacts]) {
        let servers = facts.filter { !$0.isLocal }
        let ids = Set(servers.map(\.id))
        for hostID in states.keys where !ids.contains(hostID) { states[hostID] = nil }
        for hostID in ready.keys where !ids.contains(hostID) { ready[hostID] = nil }
        for host in servers {
            let isReady = host.connection == .ready
            let was = ready[host.id]
            ready[host.id] = isReady
            guard was != isReady else { continue }
            if isReady, was != nil || isWatched { read(host.id) }
        }
    }

    // The commands.

    func read(_ hostID: String) {
        guard !state(hostID).reading else { return }
        change(hostID) { $0.reading = true }
        send(hostID, .readTailnet(PWReadTailnet())) { [weak self] answer in
            guard let self, self.states[hostID] != nil else { return }
            switch answer {
            case .success(.tailnet(let tailnet)):
                self.change(hostID) {
                    $0.tailnet = tailnet
                    $0.error = nil
                }
            case .success: self.change(hostID) { $0.error = DashboardCommandFailure.unexpected.text }
            case .failure(let failure):
                networkLogger.error("the tailnet of a host was not read: \(failure.text, privacy: .public)")
                self.change(hostID) { $0.error = failure.text }
            }
            self.change(hostID) { $0.reading = false }
        }
    }

    /// Tests one device now, or after the test that runs.
    func test(_ hostID: String, address: String) {
        let state = self.state(hostID)
        guard state.testing != address, !state.queue.contains(address) else { return }
        change(hostID) {
            $0.queue.append(address)
            $0.failures[address] = nil
        }
        next(hostID)
    }

    /// "Test all": every online device of the list, in its order.
    func testAll(_ hostID: String) {
        let online = state(hostID).tailnet?.devices.filter(\.online).map(\.address) ?? []
        for address in online { test(hostID, address: address) }
    }

    /// The tests that wait are dropped; the one that runs on the host ends there and still shows.
    func stop(_ hostID: String) {
        change(hostID) { $0.queue.removeAll() }
    }

    private func next(_ hostID: String) {
        guard state(hostID).testing == nil, let address = state(hostID).queue.first else { return }
        change(hostID) {
            $0.queue.removeFirst()
            $0.testing = address
        }
        var ask = PWTestLink()
        ask.address = address
        send(hostID, .testLink(ask)) { [weak self] answer in
            guard let self, self.states[hostID] != nil else { return }
            switch answer {
            case .success(.linkTest(let test)): self.took(test, hostID: hostID)
            case .success: self.change(hostID) { $0.failures[address] = DashboardCommandFailure.unexpected.text }
            case .failure(let failure):
                networkLogger.error("a link was not tested: \(failure.text, privacy: .public)")
                self.change(hostID) { $0.failures[address] = failure.text }
            }
            self.change(hostID) { $0.testing = nil }
            if self.state(hostID).queue.isEmpty {
                // The apps and the paths of the list may have changed while the tests ran.
                self.read(hostID)
            } else {
                self.next(hostID)
            }
        }
    }

    private func took(_ test: PWLinkTest, hostID: String) {
        change(hostID) { state in
            guard let index = state.tailnet?.devices.firstIndex(where: { $0.address == test.address }) else { return }
            state.tailnet?.devices[index].last = test
        }
    }

    private func change(_ hostID: String, _ edit: (inout NetworkHostState) -> Void) {
        var state = self.state(hostID)
        edit(&state)
        if states[hostID] != state { states[hostID] = state }
    }
}

/// How the page says a speed, a time and a path.
enum NetworkWords {
    /// "245 Mbit/s", "38.2 Mbit/s", "1.2 Gbit/s", "850 kbit/s"; nil for 0 (not measured).
    static func speed(_ bitsPerSecond: UInt64) -> String? {
        guard bitsPerSecond > 0 else { return nil }
        let mbit = Double(bitsPerSecond) / 1_000_000
        if mbit >= 1000 { return String(format: "%.1f Gbit/s", mbit / 1000) }
        if mbit >= 100 { return String(format: "%.0f Mbit/s", mbit) }
        if mbit >= 1 { return String(format: "%.1f Mbit/s", mbit) }
        return String(format: "%.0f kbit/s", max(1, mbit * 1000))
    }

    /// "8 ms"; nil for 0 (no pong).
    static func ping(_ ms: UInt32) -> String? {
        ms > 0 ? "\(ms) ms" : nil
    }

    /// "Direct", "Relay · par", or nil when the path is not known.
    static func path(_ path: PWLinkPath, relay: String) -> String? {
        switch path {
        case .direct: "Direct"
        case .relay: relay.isEmpty ? "Relay" : "Relay · \(relay)"
        default: nil
        }
    }

    /// What a path means, for its help tag.
    static func pathHelp(_ path: PWLinkPath, relay: String) -> String {
        switch path {
        case .direct: "The packets go straight between the two devices."
        case .relay:
            relay == "peer relay"
                ? "The packets go through another device of the tailnet: slower than direct."
                : "The packets go through a relay server of Tailscale\(relay.isEmpty ? "" : " (\(relay))"): slower than direct."
        default: "Tailscale does not know the path until something is sent. A test finds it."
        }
    }

    /// "Tested just now", "Tested 4 min ago", "Tested 2 h ago", "Tested 3 days ago".
    static func tested(_ ms: UInt64, now: Date) -> String {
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

    /// The device's kind of glyph from its OS as Tailscale says it.
    static func glyph(os: String) -> NetworkGlyph {
        switch os.lowercased() {
        case "ios", "android": .phone
        case "macos", "windows": .computer
        case "linux", "freebsd", "openbsd": .server
        default: .machine
        }
    }
}
