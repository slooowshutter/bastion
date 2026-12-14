import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3709Dialer: TransportDialer {
    let lab: A35Host
    let version: UInt32

    func dial() async throws -> any Transport { Link(lab: lab, id: await lab.accept(), version: version) }

    struct Link: Transport {
        let lab: A35Host
        let id: Int
        let version: UInt32
        func close() async { await lab.cut(id) }
        func send(_ frame: Data) async throws { try await lab.received(id, frame) }
        func receive() async throws -> Data? {
            guard let frame = await lab.next(id) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame),
                  case .welcome = message.body else { return frame }
            message.welcome.protocol = version
            message.welcome.hostID = "host-lab"
            message.welcome.os = "macos"
            message.welcome.build = "1.2.3"
            return try FrameCodec.encode(message)
        }
    }
}

private func a3709Report(_ onBattery: Bool = true) -> BNMachineFacts {
    BNMachineFacts.with {
        $0.measuredMs = a959NowMs
        $0.modelIdentifier = "Mac16,1"
        $0.processor = "Apple M4"
        $0.physicalCores = 10
        $0.memoryBytes = 16 << 30
        $0.osVersion = "26.1"
        $0.onBattery = onBattery
        $0.batteryPercent = 72
    }
}

@MainActor private final class A3709Scene {
    let lab = A35Host()
    let source: DashboardMachinesSource
    let board: DashboardController
    let dock: DockAppHost
    var load: DashboardMachineLoad { source.load }

    init(_ app: AppModel, version: UInt32 = Limits.protocolVersion) async throws {
        dock = try #require(app.host as? DockAppHost)
        board = try #require(dock.controller.dashboard)
        let lab = lab
        app.makeConnection = nil
        app.dialer = { _ in A3709Dialer(lab: lab, version: version) }
        var record = try #require(app.hosts["rec-home"]?.record)
        record.id = "lab"
        record.name = "Lab Mac"
        record.firstHostID = nil
        await lab.set {
            switch $0.body {
            case .readMachineFacts: .machineFacts(a3709Report())
            case .readMachineLoad: .machineLoad(BNMachineLoad.with { $0.measuredMs = a959NowMs })
            default: nil
            }
        }
        try await app.addHost(record)
        try await a35Until("the lab host stream") { app.hosts["lab"]?.state.epoch != nil }
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.read = { DashboardState(leads: [
            DashboardAgent(id: "build", hostID: "lab", workspaceID: "job", name: "Build", model: "Agent", task: "Compile", status: .running)
        ]) }
        source = .app(app, room: { nil })
        DashboardMachinesSource.register(source, for: model)
        dock.controller.home.show(page: .machines)
        let view = board.view
        let check = source.load
        try await a35Until("the verified selection") {
            view.layoutSubtreeIfNeeded()
            return check.detailsState(for: "lab") != .unavailable
        }
    }

    var reads: Int {
        get async { await lab.commands.filter { if case .readMachineFacts = $0.body { true } else { false } }.count }
    }

    func element(_ suffix: String = "") -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "dashboard.machines.details" + suffix { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func text(_ suffix: String) -> String? {
        guard let node = element(suffix) else { return nil }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?()
    }

    func hold() async throws {
        await lab.hold { if case .readMachineFacts = $0.body { true } else { false } }
        let before = await reads
        let ticket = load.detailsVisit
        load.readDetails("lab", visit: ticket)
        load.readDetails("lab", visit: ticket)
        load.readDetails("lab", visit: load.detailsVisit)
        try await a35Until("exactly one details request") { await self.reads == before + 1 }
        #expect(load.details == .reading)
    }
}

@MainActor @Test func a3709_manualCheckAndRefreshShowTheHostBatteryAndHardwareWithoutSampling() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            try await withA949App { bench in
                let scene = try await A3709Scene(bench.app)
                let style = scene.board.model.style
                let preview = style.beginPreview()
                defer { style.endPreview(preview) }
                style.preview(.preset, value: layout == .classic ? "graphite" : "notion", id: preview)
                let view = scene.board.view
                view.frame = NSRect(x: 0, y: 0, width: layout == .classic ? 360 : 1160, height: 1900)
                try await a35Until("named explicit check") {
                    scene.element()?.accessibilityLabel?() == "Check Mac details for Lab Mac" && scene.element()?.isAccessibilityEnabled?() == true
                }
                #expect(await scene.reads == 0)
                try #require(scene.element()?.accessibilityPerformPress?() == true)
                try await a35Until("verified power") { scene.text(".power")?.contains("On battery") == true }
                let facts = try #require(MachineFacts(a3709Report(), engine: "1.2.3"))
                #expect(scene.text(".hardware") == facts.hardware)
                #expect(scene.text(".system") == "macOS 26.1 · Engine 1.2.3")
                #expect(scene.text(".power") == facts.power && scene.text(".power")?.contains("Plug it in") == true)
                let stamp = facts.measured.formatted(date: .abbreviated, time: .shortened)
                #expect(scene.text(".time")?.contains(stamp) == true)
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3709-\(layout.rawValue).png")
                view.frame.size.width = layout == .classic ? 1160 : 360
                view.layoutSubtreeIfNeeded()
                #expect(await scene.reads == 1)
                await scene.lab.set { if case .readMachineFacts = $0.body { .machineFacts(a3709Report(false)) } else { nil } }
                try await a35Until("explicit refresh") { scene.element()?.accessibilityLabel?() == "Refresh Mac details for Lab Mac" }
                try #require(scene.element()?.accessibilityPerformPress?() == true)
                try await a35Until("the plugged-in reading") { scene.text(".power")?.contains("Plugged in") == true }
                #expect(scene.text(".power")?.contains("Plug it in") == false)
                #expect(await scene.reads == 2)
                let samples = await scene.lab.commands.filter { if case .readMachineLoad = $0.body { true } else { false } }
                #expect(samples.isEmpty)
                #expect(scene.load.phase == .closed)
            }
        }
    }
}

@MainActor @Test func a3709_loadingAndClosingHistoryCannotRestartOrRetireTheDetailsRead() async throws {
    try await withA949App { bench in
        let scene = try await A3709Scene(bench.app)
        let load = scene.load
        try await scene.hold()
        load.read("lab", visit: load.visit)
        try await a35Until("an independent load report") { if case .report = load.phase { true } else { false } }
        load.close(load.visit)
        #expect(load.details == .reading)
        await scene.lab.release()
        try await a35Until("one finished check") { if case .report = load.details { true } else { false } }
        #expect(await scene.reads == 1)
        let stale = load.detailsVisit
        load.show(nil, from: scene.source)
        #expect(load.details == .unavailable)
        load.show("lab", from: scene.source)
        try await a35Until("a clean new visit") { load.details == .closed }
        load.readDetails("lab", visit: stale)
        #expect(await scene.reads == 1)
    }
}

@MainActor @Test func a3709_staleButtonsDisconnectionAndSelectionRejectPendingOrCoveredReads() async throws {
    try await withA949App { bench in
        let scene = try await A3709Scene(bench.app)
        let load = scene.load
        let old = load.detailsVisit
        scene.dock.setSheet(NSView(frame: scene.dock.rootView.bounds))
        load.readDetails("lab", visit: old)
        #expect(load.details == .closed)
        scene.dock.setSheet(nil)
        try await scene.hold()
        load.show("rec-home", from: scene.source)
        await scene.lab.release()
        try await a35Until("a different Mac") { load.detailsState(for: "rec-home") == .closed }
        #expect(load.detailsState(for: "lab") == .unavailable)
        load.show("lab", from: scene.source)
        try await a35Until("the new selection") { load.detailsState(for: "lab") == .closed }
        load.readDetails("lab", visit: old)
        try await scene.hold()
        await scene.lab.cut(1)
        try await a35Until("disconnected visit") { !load.details.expanded }
        #expect(await scene.reads == 2)
        let other: [BNReadMachineFacts] = await bench.sent { if case .readMachineFacts(let value) = $0 { value } else { nil } }
        #expect(other.isEmpty)
    }
}

@MainActor @Test func a3709_unsupportedRefusedAndPartialReadingsStayDistinct() async throws {
    try await withA949App { bench in
        let scene = try await A3709Scene(bench.app, version: Limits.protocolVersionMin)
        #expect(scene.load.details == .unsupported)
        scene.load.readDetails("lab", visit: scene.load.detailsVisit)
        #expect(await scene.reads == 0)
    }
    try await withA949App { bench in
        let scene = try await A3709Scene(bench.app)
        let load = scene.load
        await scene.lab.set { _ in a35Error(.failedPrecondition, "diagnostic text") }
        load.readDetails("lab", visit: load.detailsVisit)
        try await a35Until("safe refusal") { if case .failed = load.details { true } else { false } }
        #expect(load.details == .failed("This Mac couldn’t report hardware or power details."))
        let partial = BNMachineFacts.with { $0.measuredMs = a959NowMs; $0.batteryPercent = 0 }
        await scene.lab.set { _ in .machineFacts(partial) }
        load.readDetails("lab", visit: load.detailsVisit)
        try await a35Until("explicit retry") { if case .report = load.details { true } else { false } }
        guard case .report(let report) = load.details else { Issue.record("Missing report"); return }
        #expect(report.onBattery == nil && report.power == "0% charge")
        #expect(report.hardware == nil && report.system == nil && report.engine == "1.2.3")
        #expect(await scene.reads == 2)
    }
}
