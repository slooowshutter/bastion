import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// A35's controllable transport with a real welcome identity for the second host.
private struct A3696Dialer: TransportDialer {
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
            return try FrameCodec.encode(message)
        }
    }
}

private func a3696Report() -> BNMachineLoad {
    var report = BNMachineLoad()
    report.measuredMs = 1_798_200_000_000
    let readings: [UInt32] = [0, 9, 15, 11, 0, 49, 62, 35, 18, 12, 8, 41, 12, 29, 10, 9, 21, 17, 7]
    for (index, cpu) in readings.enumerated() {
        var row = BNMachineLoadSample()
        row.atMs = report.measuredMs - UInt64(readings.count - 1 - index) * UInt64(Limits.hotSampleEvery) * 1_000
        row.processes = 30
        row.agents = 1
        if index > 0 { row.processorPercent = cpu }
        if index != 8 { row.memoryPercent = UInt32(40 + index) }
        report.samples.append(row)
    }
    return report
}

@MainActor private final class A3696Scene {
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
        app.dialer = { _ in A3696Dialer(lab: lab, version: version) }
        var record = try #require(app.hosts["rec-home"]?.record)
        record.id = "lab"
        record.name = "Lab Mac"
        record.firstHostID = nil
        let report = a3696Report()
        await lab.set { if case .readMachineLoad = $0.body { .machineLoad(report) } else { nil } }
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
        let history = source.load
        try await a35Until("the verified selection") {
            view.layoutSubtreeIfNeeded()
            return history.state(for: "lab") != .unavailable
        }
    }

    var reads: Int {
        get async { await lab.commands.filter { if case .readMachineLoad = $0.body { true } else { false } }.count }
    }

    func hold() async throws {
        await lab.hold { if case .readMachineLoad = $0.body { true } else { false } }
        let previous = await reads
        let visit = load.visit
        load.read("lab", visit: visit)
        load.read("lab", visit: visit)
        try #require(load.phase == .reading)
        try await a35Until("one read is on its way") { await self.reads == previous + 1 }
    }
}

@MainActor private func a3696Element(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3696_onlyAnExplicitPressStartsTheSelectedHostAndResizingNeverRefreshes() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            try await withA949App { bench in
                let scene = try await A3696Scene(bench.app)
                let view = scene.board.view
                let width: CGFloat = layout == .classic ? 360 : 1160
                view.frame = NSRect(x: 0, y: 0, width: width, height: 2100)
                let id = "dashboard.machines.load"
                try await a35Until("the named Load history action") {
                    a3696Element(view, id)?.accessibilityLabel?() == "Load history for Lab Mac"
                }
                #expect(await scene.reads == 0)
                let button = try #require(a3696Element(view, id))
                try #require(button.accessibilityPerformPress?() == true)
                try await a35Until("the shared chart is accessible") { a3696Element(view, "machine.load.chart") != nil }
                let hour = try #require(a3696Element(view, "machine.load.hour"))
                #expect(hour.accessibilityRole?() == NSAccessibility.Role.button)
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3696-\(layout.rawValue).png")
                view.frame.size.width = width == 360 ? 1160 : 360
                view.layoutSubtreeIfNeeded()
                #expect(await scene.reads == 1)
                let refresh = try #require(a3696Element(view, id + ".refresh"))
                try #require(refresh.accessibilityPerformPress?() == true)
                try await a35Until("one explicit refresh") { await scene.reads == 2 }
                try await a35Until("the refresh report") { if case .report = scene.load.phase { true } else { false } }
                let close = try #require(a3696Element(view, id))
                try #require(close.accessibilityPerformPress?() == true)
                try await a35Until("the old chart is dropped") { scene.load.phase == .closed && a3696Element(view, "machine.load.chart") == nil }
                let elsewhere: [BNReadMachineLoad] = await bench.sent { if case .readMachineLoad(let body) = $0 { body } else { nil } }
                #expect(elsewhere.isEmpty)
                #expect(await scene.reads == 2)
            }
        }
    }
}

@MainActor @Test func a3696_hiddenChangedAndUnsupportedTargetsCannotStartSampling() async throws {
    try await withA949App { bench in
        let scene = try await A3696Scene(bench.app, version: Limits.protocolVersionMin)
        #expect(scene.load.phase == .unsupported)
        scene.load.read("lab", visit: scene.load.visit)
        #expect(await scene.reads == 0)
    }
    try await withA949App { bench in
        let scene = try await A3696Scene(bench.app)
        let load = scene.load
        let old = load.visit
        scene.dock.setSheet(NSView(frame: scene.dock.rootView.bounds))
        load.read("lab", visit: old)
        #expect(load.phase == .closed)
        scene.dock.setSheet(nil)
        load.read("lab", visit: old)
        scene.board.model.cameForward()
        load.refresh()
        try await a35Until("a fresh visit") { load.phase == .closed && load.visit != old }
        load.read("lab", visit: old)
        let original = try #require(bench.app.hosts["lab"])
        bench.app.hosts["lab"]?.record.firstHostID = "other"
        load.read("lab", visit: load.visit)
        #expect(load.state(for: "lab") == .unavailable)
        bench.app.hosts["lab"] = original
        scene.board.model.page = .overview
        load.read("lab", visit: load.visit)
        #expect(load.state(for: "lab") == .unavailable)
        #expect(await scene.reads == 0)
    }
}

@MainActor @Test func a3696_coveredOrChangedSelectionDropsRepliesAndNeverReadsAnotherHost() async throws {
    try await withA949App { bench in
        let scene = try await A3696Scene(bench.app)
        let load = scene.load
        try await scene.hold()
        scene.dock.setSheet(NSView(frame: scene.dock.rootView.bounds))
        await scene.lab.release()
        try await a35Until("the covered read has been discarded") { load.phase == .closed }
        scene.dock.setSheet(nil)
        try await scene.hold()
        let old = load.visit
        load.show("rec-home", from: scene.source)
        await scene.lab.release()
        try await a35Until("switching without sampling") { load.state(for: "rec-home") == .closed }
        load.show("lab", from: scene.source)
        try await a35Until("back to the lab host without its old chart") { load.state(for: "lab") == .closed }
        load.read("lab", visit: old)
        #expect(await scene.reads == 2)
        let elsewhere: [BNReadMachineLoad] = await bench.sent { if case .readMachineLoad(let body) = $0 { body } else { nil } }
        #expect(elsewhere.isEmpty)
    }
}

@MainActor @Test func a3696_connectionReplacementAndDisconnectRetireTheReport() async throws {
    try await withA949App { bench in
        let scene = try await A3696Scene(bench.app)
        let load = scene.load
        load.read("lab", visit: load.visit)
        try await a35Until("a checked load series") { if case .report = load.phase { true } else { false } }
        let report = try #require(MachineLoadSeries(a3696Report()))
        #expect(load.phase == .report(report))
        let original = try #require(bench.app.hosts["lab"])
        let old = load.visit
        let replacement = try #require(bench.app.hosts["rec-home"]?.connection)
        bench.app.hosts["lab"]?.connection = replacement
        bench.app.render()
        #expect(!load.phase.expanded)
        bench.app.hosts["lab"] = original
        bench.app.render()
        try await a35Until("the live connection is eligible again") { load.phase == .closed }
        load.read("lab", visit: old)
        try await scene.hold()
        await scene.lab.cut(1)
        try await a35Until("the disconnected visit has ended") { !load.phase.expanded }
        #expect(await scene.reads == 2)
    }
}

@MainActor @Test func a3696_refusalsHaveSafeWordingAndRetryIsAnExplicitRead() async throws {
    try await withA949App { bench in
        let scene = try await A3696Scene(bench.app)
        let load = scene.load
        await scene.lab.set { if case .readMachineLoad = $0.body { a35Error(.invalidArgument, "diagnostic text") } else { nil } }
        load.read("lab", visit: load.visit)
        try await a35Until("old host advice") { if case .failed = load.phase { true } else { false } }
        #expect(load.phase == .failed("Update Bastion on this machine to read load history."))
        await scene.lab.set { if case .readMachineLoad = $0.body { a35Error(.failedPrecondition, "diagnostic text") } else { nil } }
        load.read("lab", visit: load.visit)
        try await a35Until("general refusal") { if case .failed = load.phase { true } else { false } }
        #expect(load.phase == .failed("Couldn’t read load history. Check the connection and refresh."))
        await scene.lab.set { if case .readMachineLoad = $0.body { .machineLoad(a3696Report()) } else { nil } }
        load.read("lab", visit: load.visit)
        try await a35Until("a successful retry") { if case .report = load.phase { true } else { false } }
        #expect(await scene.reads == 3)
    }
}

@MainActor @Test func a3696_fixtureWithoutAnAppCannotQueryLoad() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.attachDashboardSample()
    scene.controller.home.show(page: .machines)
    scene.root.layoutSubtreeIfNeeded()
    let board = try #require(scene.controller.dashboard)
    let source = try #require(DashboardMachinesSource.of(board.model))
    #expect(source.app == nil)
    source.load.show(DashboardMachinesSource.sampleThisMac, from: source)
    source.load.read(DashboardMachinesSource.sampleThisMac, visit: source.load.visit)
    #expect(source.load.phase == .unavailable)
}
