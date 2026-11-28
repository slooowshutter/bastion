import Foundation
import BastionKit
import os

// Part 20 (CONTRACTS-8.md 20.4). What the Network page reads of each server
// Mac and asks of it: `read_tailnet` when the page shows and when the host
// connects, and `test_link` for one device or for every online device, one
// after the other (the host runs one test at a time). A test's answer goes
// to the device of its host and address, also when the page went away.

private let networkLogger = Logger(subsystem: "bastion", category: "settings.network")

/// One server Mac's tailnet as the page holds it (the kit's, shared with the iPhone).
typealias NetworkHostState = TailnetSpeed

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
        send(hostID, .readTailnet(BNReadTailnet())) { [weak self] answer in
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
        change(hostID) { $0.ask(address) }
        next(hostID)
    }

    /// "Test all": every online device of the list, in its order.
    func testAll(_ hostID: String) {
        change(hostID) { $0.askAll() }
        next(hostID)
    }

    /// The tests that wait are dropped; the one that runs on the host ends there and still shows.
    func stop(_ hostID: String) {
        change(hostID) { $0.stop() }
    }

    private func next(_ hostID: String) {
        var state = self.state(hostID)
        guard let address = state.next() else { return }
        states[hostID] = state
        var ask = BNTestLink()
        ask.address = address
        send(hostID, .testLink(ask)) { [weak self] answer in
            guard let self, self.states[hostID] != nil else { return }
            var test: BNLinkTest?
            var failure: String?
            switch answer {
            case .success(.linkTest(let result)): test = result
            case .success: failure = DashboardCommandFailure.unexpected.text
            case .failure(let error):
                networkLogger.error("a link was not tested: \(error.text, privacy: .public)")
                failure = error.text
            }
            var over = false
            self.change(hostID) { over = $0.ended(address, test: test, failure: failure) }
            if over { self.read(hostID) } else { self.next(hostID) }
        }
    }

    private func change(_ hostID: String, _ edit: (inout NetworkHostState) -> Void) {
        var state = self.state(hostID)
        edit(&state)
        if states[hostID] != state { states[hostID] = state }
    }
}

/// The Mac's glyph of a device of the tailnet.
extension TailnetWords.Kind {
    var glyph: NetworkGlyph {
        switch self {
        case .phone: .phone
        case .computer: .computer
        case .server: .server
        case .other: .machine
        }
    }
}
