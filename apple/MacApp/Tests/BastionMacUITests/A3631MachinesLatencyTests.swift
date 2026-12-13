import AppKit
import BastionKit
import Combine
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a3631_onlyRemoteReadyCardsShowNonnegativeTimes() throws {
    var fact = AppModel.MachineFacts(
        id: "mac", name: "Home", isLocal: false, connection: .ready, reason: "", failed: false,
        build: "", os: "", workspaces: nil, canApprove: false)
    @MainActor func card(_ time: Int?) throws -> DashboardMachine {
        let machines = DashboardMachine.make(
            facts: [fact], hosts: [], state: DashboardState(), thisMac: .current, roundTrip: { _ in time })
        return try #require(machines.first)
    }
    #expect(try card(18).timedLink == "Tailscale, 18 ms")
    #expect(try card(0).timedLink == "Tailscale, <1 ms")
    #expect(try card(-1).timedLink == "Tailscale")
    #expect(try card(nil).timedLink == "Tailscale")
    fact.connection = .unverified
    #expect(try card(9).timedLink == "Tailscale")
    fact.connection = .disconnected
    #expect(try card(9).timedLink == "Tailscale")
    fact.connection = .ready
    fact.isLocal = true
    #expect(try card(1).timedLink == "This computer")
}

@MainActor @Test func a3631_readingsStayWithTheVerifiedRecordAndCurrentConnection() async throws {
    try await withA949App { bench in
        let app = bench.app
        let source = DashboardMachinesSource.app(app)
        let fact = try #require(source.facts().first)
        let id = fact.id
        let original = try #require(app.hosts[id])
        let connection = original.connection
        defer {
            app.hosts[id] = original
            source.watch(false)
        }
        // The in-memory host returns an actual matching pong.
        await connection.probe()
        try await a923Until("a pong") { connection.roundTripMilliseconds != nil }
        #expect(source.roundTrip(fact) == nil)
        source.watch(true)
        let time = try #require(connection.roundTripMilliseconds)
        #expect(source.roundTrip(fact) == time)
        var stale = fact
        stale.id = "different"
        #expect(source.roundTrip(stale) == nil)
        stale = fact
        stale.failed = true
        #expect(source.roundTrip(stale) == nil)
        app.hosts[id]?.record.firstHostID = nil
        #expect(source.roundTrip(fact) == nil)
        app.hosts[id]?.record.firstHostID = "M\u{e9}"
        app.hosts[id]?.welcomeHostID = "Me\u{301}"
        #expect(source.roundTrip(fact) == nil)
        app.hosts[id] = original
        app.hosts[id]?.connectionState = .disconnected
        #expect(source.roundTrip(fact) == nil)
        app.hosts[id] = original
        let replacement = try await a923Connect(A923Host())
        let redraws = A949Kept<Bool>()
        let observer = source.objectWillChange.sink { _ in redraws.values.append(true) }
        defer { observer.cancel() }
        // A fresh time can round to the same millisecond as a previous one.
        NotificationCenter.default.post(name: Connection.roundTripChanged, object: connection)
        #expect(redraws.values.count == 1)
        app.hosts[id]?.connection = replacement
        #expect(source.roundTrip(fact) == nil)
        NotificationCenter.default.post(name: Connection.roundTripChanged, object: connection)
        #expect(redraws.values.count == 1)
        app.hosts[id] = original
        await replacement.stop()
        #expect(source.roundTrip(fact) == time)
        source.watch(false)
        #expect(source.roundTrip(fact) == nil)
        let hidden = redraws.values.count
        NotificationCenter.default.post(name: Connection.roundTripChanged, object: connection)
        #expect(redraws.values.count == hidden)
        source.watch(true)
        #expect(source.roundTrip(fact) == time)
    }
}

@MainActor private func a3631Words(_ view: NSView) -> [String] {
    view.layoutSubtreeIfNeeded()
    var words: [String] = []
    var pending = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = pending.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        let value: (() -> Any?)? = node.accessibilityValue
        if let label = node.accessibilityLabel?() { words.append(label) }
        if let text = value?() as? String { words.append(text) }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return words
}

@MainActor @Test func a3631_liveCardsAndFactsGainAndLoseTheirTimeInBothLayouts() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            try await withA949App { bench in
                let defaults = MemoryDefaults()
                let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
                let source = DashboardMachinesSource.app(bench.app)
                DashboardMachinesSource.register(source, for: model)
                model.page = .machines
                let fact = try #require(source.facts().first)
                let connection = try #require(bench.app.chat.connection(fact.id))
                let view = NSHostingView(rootView: DashboardMachinesPage(model: model))
                view.sizingOptions = []
                let width: CGFloat = layout == .classic ? 360 : 1190
                let window = host(view, size: NSSize(width: width, height: 1100))
                defer { window.close() }
                try await a923Until("unmeasured remote Mac") {
                    a3631Words(view).contains { $0.contains("No recent measurement") }
                }
                await connection.probe()
                try await a923Until("the in-memory Mac answers") { connection.roundTripMilliseconds != nil }
                let ms = try #require(connection.roundTripMilliseconds)
                let latency = ms == 0 ? "<1 ms" : "\(ms) ms"
                try await a923Until("the measured card and its facts") {
                    let words = a3631Words(view)
                    return words.contains("Tailscale, \(latency)") && words.contains { $0.contains("Round trip") && $0.contains(latency) }
                }
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3631-\(layout.rawValue).png")
                var opened = false
                MachinesFeed.of(bench.app).present = { _, _, aligned in opened = aligned; return false }
                #expect(press(view, DashboardMachinesID.menu(fact.id)))
                #expect(opened)
                await connection.stop()
                try await a923Until("loss of the connection clears both readings") {
                    let words = a3631Words(view)
                    return !words.contains { $0.contains(latency) } && words.contains { $0.contains("No recent measurement") }
                }
            }
        }
    }
}
