import AppKit
import BastionKit
import Combine
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4041_onlyTheCurrentVerifiedSocketCanRefreshItsOwnVisibleRow() async throws {
    try await withA949App { bench in
        let app = bench.app
        let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
        model.app = app
        model.page = .machines
        let feed = MachinesFeed.of(app)
        feed.watch(true)
        let visit = MachinesLatency()
        let fact = try #require(feed.facts.first)
        let row = MachineEntry.line(fact, thisMac: .current)
        let original = try #require(app.hosts[row.id])
        let connection = original.connection
        defer {
            app.hosts[row.id] = original
            visit.show(nil, in: model)
            feed.watch(false)
        }
        visit.show(feed, in: model)
        #expect(visit.time(for: row) == nil)
        await connection.probe()
        try await a923Until("the test host answers the existing transport probe") { connection.roundTripMilliseconds != nil }
        let ms = try #require(connection.roundTripMilliseconds)
        let value = ms == 0 ? "<1 ms" : "\(ms) ms"
        #expect(visit.time(for: row) == value)
        var stale = fact
        stale.isLocal = true
        #expect(visit.time(for: MachineEntry.line(stale, thisMac: .current)) == nil)
        stale = fact
        stale.name += " replaced"
        #expect(visit.time(for: MachineEntry.line(stale, thisMac: .current)) == nil)
        stale = fact
        stale.id = "another-host"
        #expect(visit.time(for: MachineEntry.line(stale, thisMac: .current)) == nil)
        app.hosts[row.id]?.record.firstHostID = "M\u{e9}"
        app.hosts[row.id]?.welcomeHostID = "Me\u{301}"
        #expect(visit.time(for: row) == nil)
        app.hosts[row.id] = original
        app.hosts[row.id]?.connectionState = .disconnected
        #expect(visit.time(for: row) == nil)
        app.hosts[row.id] = original
        app.hosts[row.id]?.failure = "Disconnected"
        #expect(visit.time(for: row) == nil)
        app.hosts[row.id] = original
        model.app = nil
        #expect(visit.time(for: row) == nil)
        model.app = app
        model.page = .account
        #expect(visit.time(for: row) == nil)
        model.page = .machines
        let replacement = try await a923Connect(A923Host())
        let updates = A949Kept<Bool>()
        let observer = visit.objectWillChange.sink { updates.values.append(true) }
        defer { observer.cancel() }
        NotificationCenter.default.post(name: Connection.roundTripChanged, object: connection)
        #expect(updates.values.count == 1)
        app.hosts[row.id]?.connection = replacement
        feed.refresh()
        #expect(visit.time(for: row) == nil)
        let replaced = updates.values.count
        NotificationCenter.default.post(name: Connection.roundTripChanged, object: connection)
        #expect(updates.values.count == replaced)
        app.hosts[row.id] = original
        feed.refresh()
        await replacement.stop()
        #expect(visit.time(for: row) == value)
        visit.show(nil, in: model)
        let hidden = updates.values.count
        NotificationCenter.default.post(name: Connection.roundTripChanged, object: connection)
        #expect(visit.time(for: row) == nil && updates.values.count == hidden)
        visit.show(feed, in: model, found: [MachinesPageRows.addPhone])
        let filtered = updates.values.count
        NotificationCenter.default.post(name: Connection.roundTripChanged, object: connection)
        #expect(visit.time(for: row) == nil && updates.values.count == filtered)
        visit.filter([MachinesPageRows.host(row.id)])
        #expect(visit.time(for: row) == value)
    }
}

@MainActor private func a4041Labels(_ view: NSView) -> [String] {
    view.layoutSubtreeIfNeeded()
    var labels: [String] = []
    var nodes = [view as AnyObject]
    var seen: [ObjectIdentifier: AnyObject] = [:]
    while let node = nodes.popLast() {
        guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
        if let label = node.accessibilityLabel?() { labels.append(label) }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return labels
}

@MainActor @Test func a4041_theMountedMachineAndSearchResultSpeakTheLiveRoundTrip() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

    try await withA949App { bench in
        let app = bench.app
        let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
        model.app = app
        model.page = .machines
        let feed = MachinesFeed.of(app)
        let fact = try #require(feed.facts.first)
        let connection = try #require(app.hosts[fact.id]?.connection)
        let page = SettingsPage.machines
        let view = NSHostingView(rootView: page.view(model))
        view.sizingOptions = []
        let window = host(view, size: NSSize(width: 520, height: 600))
        defer { window.close() }
        try await a923Until("plain connected label before a reading") { a4041Labels(view).contains("Connected") }
        await connection.probe()
        try await a923Until("measured reply") { connection.roundTripMilliseconds != nil }
        let ms = try #require(connection.roundTripMilliseconds)
        let label = ms == 0 ? "Connected, <1 ms" : "Connected, \(ms) ms"
        try await a923Until("Settings reads the remote round trip") { a4041Labels(view).contains(label) }
        model.query = fact.name
        let result = try #require(page.rows(model).first { $0.id == MachinesPageRows.host(fact.id) })
        view.rootView = page.results(model, [result])
        window.setContentSize(NSSize(width: 360, height: 320))
        try await a923Until("the result keeps its VoiceOver label") { a4041Labels(view).contains(label) }
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4041-machine.png")
        await connection.stop()
        try await a923Until("no time survives disconnect") {
            !a4041Labels(view).contains(label)
        }
        view.rootView = AnyView(EmptyView())
        try await a923Until("no remaining Settings listeners") {
            view.layoutSubtreeIfNeeded()
            return feed.latencyVisits.allObjects.isEmpty
        }
    }
}
