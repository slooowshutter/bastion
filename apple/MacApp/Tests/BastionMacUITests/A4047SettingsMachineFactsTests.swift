import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

// Give each in-memory peer a distinct verified welcome and platform.
private struct A4047Dialer: TransportDialer {
    let host: A35Host
    let name: String

    func dial() async throws -> any Transport { Link(peer: self, id: await host.accept()) }

    struct Link: Transport {
        let peer: A4047Dialer
        let id: Int
        func close() async { await peer.host.cut(id) }
        func send(_ frame: Data) async throws { try await peer.host.received(id, frame) }
        func receive() async throws -> Data? {
            guard let frame = await peer.host.next(id) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame),
                  case .welcome = message.body else { return frame }
            message.welcome.protocol = Limits.protocolVersion
            message.welcome.hostID = "host-" + peer.name
            message.welcome.os = peer.name == "VM" ? "linux" : "macos"
            message.welcome.build = "1.2.3"
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor private func a4047Add(_ name: String, to app: AppModel) async throws -> A35Host {
    let host = A35Host()
    await host.set { command in
        switch command.body {
        case .readMachineFacts:
            .machineFacts(BNMachineFacts.with {
                $0.measuredMs = a959NowMs
                $0.modelIdentifier = "Mac16,1"
                $0.processor = "Apple M4"
                $0.osVersion = "26.1"
                $0.onBattery = true
            })
        case .readMachineLoad:
            .machineLoad(BNMachineLoad.with { $0.measuredMs = a959NowMs })
        default: nil
        }
    }
    app.makeConnection = nil
    app.dialer = { _ in A4047Dialer(host: host, name: name) }
    var record = try #require(app.hosts["rec-home"]?.record)
    record.id = name
    record.name = name
    record.firstHostID = nil
    try await app.addHost(record)
    try await a35Until("the live \(name) host") { app.hosts[name]?.state.epoch != nil }
    return host
}

private func a4047Reads(_ host: A35Host) async -> [String] {
    await host.commands.compactMap { command in
        switch command.body {
        case .readMachineFacts: "facts"
        case .readMachineLoad: "load"
        default: nil
        }
    }
}

@MainActor private func a4047Nodes(in view: NSView) -> [AnyObject] {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = [ObjectIdentifier: AnyObject]()
    while let node = nodes.popLast() {
        guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return Array(seen.values)
}

@MainActor @Test func a4047_fourRowsKeepExplicitSeparateMacAndLoadChecksAtBothWidths() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

    try await withA949App { bench in
        let app = bench.app
        let lab = try await a4047Add("Lab", to: app)
        let other = try await a4047Add("Studio", to: app)
        let linux = try await a4047Add("VM", to: app)
        let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
        model.app = app
        model.page = .machines
        let view = NSHostingView(rootView: SettingsPage.machines.view(model))
        view.sizingOptions = []
        let window = host(view, size: NSSize(width: SettingsMetrics.pageWidth, height: 1100))
        defer { window.close() }

        @MainActor func controls(_ key: String) -> [AnyObject] {
            a4047Nodes(in: view).filter { $0.accessibilityIdentifier?() == "dashboard.machines." + key }
        }
        @MainActor func button(_ key: String, _ label: String) -> AnyObject? {
            controls(key).first { $0.accessibilityLabel?() == label + " for Lab" }
        }
        @MainActor func text(_ key: String) -> String? {
            guard let node = controls(key).first else { return nil }
            let value: (() -> Any?)? = node.accessibilityValue
            return value?() as? String ?? node.accessibilityLabel?()
        }
        try await a35Until("four load actions and three available Macs") {
            controls("load").count == 4 && controls("details").count == 3
        }
        #expect(!controls("details").contains { $0.accessibilityLabel?() == "Check Mac details for VM" })
        #expect(await a4047Reads(lab).isEmpty)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4047-four.png")
        window.setContentSize(NSSize(width: 360, height: 1500))
        try #require(button("details", "Check Mac details")?.accessibilityPerformPress?() == true)
        try await a35Until("the verified narrow report") { text("details.system") == "macOS 26.1 · Engine 1.2.3" }
        #expect(text("details.hardware") == "Mac16,1 · Apple M4")
        #expect(text("details.power")?.contains("Plug it in") == true)
        #expect(text("details.time")?.contains("Lab") == true)
        #expect(await a4047Reads(lab) == ["facts"])
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4047-narrow.png")
        try #require(button("load", "Load history")?.accessibilityPerformPress?() == true)
        try await a35Until("an independent load check") { await a4047Reads(lab) == ["facts", "load"] }
        #expect(text("details.hardware") == "Mac16,1 · Apple M4")
        try #require(button("details", "Refresh Mac details")?.accessibilityPerformPress?() == true)
        try await a35Until("only the chosen Mac refreshes") { await a4047Reads(lab) == ["facts", "load", "facts"] }
        #expect(await a4047Reads(other).isEmpty)
        #expect(await a4047Reads(linux).isEmpty)
        model.query = "Lab"
        try await a35Until("search cannot display the report or launch a check") {
            controls("details").isEmpty && controls("details.hardware").isEmpty
        }
    }
}

@MainActor @Test func a4047_replacementAndLeavingSettingsRetirePendingAndStaleChecks() async throws {
    try await withA949App { bench in
        let app = bench.app
        let lab = try await a4047Add("Lab", to: app)
        let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
        model.page = .machines
        model.app = app
        let load = DashboardMachineLoad()
        load.show("Lab", in: model)
        try await a35Until("a verified visit") { load.detailsState(for: "Lab") == .closed }
        let first = load.detailsVisit
        model.confirmingRestore = true
        load.readDetails("Lab", visit: first)
        model.confirmingRestore = false
        #expect(load.details == .closed)
        await lab.hold { if case .readMachineFacts = $0.body { true } else { false } }
        load.readDetails("Lab", visit: first)
        try await a35Until("the unanswered request") { await a4047Reads(lab) == ["facts"] }
        let replaced = load.detailsVisit
        let original = try #require(app.hosts["Lab"])
        app.hosts["Lab"]?.welcomeHostID = "replaced"
        load.refresh()
        #expect(load.detailsState(for: "Lab") == .unavailable)
        app.hosts["Lab"] = original
        load.refresh()
        await lab.release()
        try await a35Until("replacement starts closed") { load.detailsState(for: "Lab") == .closed }
        load.readDetails("Lab", visit: replaced)
        #expect(load.details == .closed)
        let current = load.detailsVisit
        load.show(nil, in: model)
        load.readDetails("Lab", visit: current)
        #expect(load.details == .unavailable)
        #expect(await a4047Reads(lab) == ["facts"])
    }
}
