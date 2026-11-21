import AppKit
import Foundation
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Card A974. The Dashboard's pages of the app's data (Machines, Tools,
// Usage) show the fixture's made-up sample only where the fixture says so,
// never because the app is not registered yet; with no app and no fixture,
// "Not connected yet". A965's "needs you" counts questions only; this Mac's
// room is read on the page's appearing and its minute, not at each draw. An
// app on the dock (`dockHost()`) with no host; no window on the screen, and
// the real Settings window's registration is never touched (a test's own app
// stands for it, `DashboardModel.registeredApp`).

private let a974Shots = URL(fileURLWithPath: "/tmp/a974-shots")

/// The app that a test registers, in place of `SettingsWindowController.register`.
@MainActor
private final class A974Registered {
    var app: AppModel?
}

/// An app on its dock, whose Dashboard reads the app only once the test registers it.
@MainActor
private final class A974Bench {
    let app: AppModel
    let dock: DockAppHost
    let dashboard: DashboardController
    let registered = A974Registered()
    private let suite = "pitwall.test.a974.\(UUID().uuidString)"
    private let root = URL(fileURLWithPath: "/tmp/pw-a974-\(UUID().uuidString.prefix(8))")

    init() throws {
        dock = dockHost()
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A974Tokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.appIsActive = { false }
        app.openSettings = { _ in Issue.record("no Settings window opens in this test") }
        app.work.openSettings = { _ in Issue.record("no Settings window opens in this test") }
        dashboard = try #require(dock.controller.dashboard)
        let registered = registered
        dashboard.model.registeredApp = { registered.app }
    }

    /// What `SettingsWindowController.register` does for the Dashboard: the app is there, and the pages are told.
    func register() {
        registered.app = app
        dashboard.model.appRegistered()
    }

    func open(_ page: DashboardPageID) {
        dock.controller.openDashboard(page: page, alone: true)
        layout()
    }

    func layout() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        dashboard.view.layoutSubtreeIfNeeded()
    }

    @discardableResult
    func shot(_ name: String) throws -> Data {
        layout()
        let view = dashboard.view
        let png = try Snapshotter.png(of: view, size: view.bounds.size)
        try FileManager.default.createDirectory(at: a974Shots, withIntermediateDirectories: true)
        try png.write(to: a974Shots.appendingPathComponent(name))
        return png
    }

    func stop() async {
        await app.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

private struct A974Tokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor @Test func a974_aPageDrawnBeforeTheAppShowsNoSampleThenTheAppsDataOnceRegistered() async throws {
    let bench = try A974Bench()
    let model = bench.dashboard.model
    #expect(!model.isFixture, "the app's Dashboard is not the fixture's")

    // Machines and Tools before the app: no source, so no sample; and nothing kept for later.
    bench.open(.machines)
    #expect(DashboardMachinesSource.of(model) == nil)
    let machinesBefore = try bench.shot("machines-before.png")
    bench.open(.tools)
    #expect(DashboardToolsSource.of(model) == nil)
    // Usage before the app: "Not connected yet", and none of the fixture's accounts or numbers.
    bench.open(.usage)
    let usage = DashboardUsage.of(model)
    usage.show()
    #expect(usage.data.notConnected && usage.data.accounts.isEmpty && usage.data.summary.points.isEmpty && usage.data.byWorkspace.isEmpty)
    #expect(!usage.data.accounts.contains { UsageFixture.accounts.contains($0) })
    try bench.shot("usage-before.png")

    // The app is registered: each page reads it.
    bench.register()
    bench.open(.machines)
    let machines = try #require(DashboardMachinesSource.of(model), "the app's source, once it is there")
    #expect(machines.facts() == bench.app.machineFacts, "the app's hosts, not the fixture's")
    let machinesAfter = try bench.shot("machines-after.png")
    #expect(machinesAfter != machinesBefore)
    bench.open(.tools)
    let tools = try #require(DashboardToolsSource.of(model))
    #expect(tools.hosts().map(\.chip.id) == bench.app.work.hosts().map(\.chip.id))
    bench.open(.usage)
    try await waitUntil("the Usage page asked the app", seconds: 30) {
        bench.layout()
        return !usage.data.notConnected
    }
    #expect(usage.data.accounts.isEmpty, "the app's accounts: it has no host, so none")
    await bench.stop()
}

@MainActor @Test func a974_theFixtureIsChosenByItsSceneNeverByAMissingApp() async throws {
    // The fixture's scene says so: its pages draw its sample.
    let fixture = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    fixture.attachDashboardSample()
    let model = try #require(fixture.dashboard?.model)
    #expect(model.isFixture)
    let usage = DashboardUsage.of(model)
    usage.show()
    #expect(!usage.data.notConnected && usage.data.accounts == UsageFixture.accounts)

    // An app's window whose app is not registered: no sample on any page.
    let bench = try A974Bench()
    let other = DashboardUsage.of(bench.dashboard.model)
    other.show()
    #expect(other.data.notConnected && other.data.accounts.isEmpty)
    #expect(DashboardMachinesSource.of(bench.dashboard.model) == nil && DashboardToolsSource.of(bench.dashboard.model) == nil)
    await bench.stop()
}

private func a974Agent(_ id: String, _ status: DashboardAgent.Status, workspace: String = "w1") -> DashboardAgent {
    DashboardAgent(id: id, hostID: "home", workspaceID: workspace, name: id, model: "Opus 5.5", task: id, status: status)
}

@MainActor @Test func a974_needsYouCountsTheQuestionsAndTheFailedAreNamedApart() {
    var facts = AppModel.MachineFacts(
        id: "home", name: "Home Mac", isLocal: false, connection: .ready, reason: "", failed: false, build: "b", os: "macos", workspaces: 3,
        canApprove: true)
    facts.workspaces = 3
    var work = WorkState()
    var project = PWProject()
    project.projectID = "p"
    project.name = "fitfight"
    work.projects = [project]
    work.workspaces = (1...3).map { index in
        var workspace = PWWorkspace()
        workspace.workspaceID = "w\(index)"
        workspace.projectID = "p"
        workspace.name = "w\(index)"
        workspace.state = .ready
        return workspace
    }
    var state = DashboardState()
    state.leads = [a974Agent("a", .needsYou), a974Agent("b", .failed, workspace: "w2"), a974Agent("c", .failed, workspace: "w3"), a974Agent("d", .running)]
    let machine = DashboardMachine.make(
        facts: [facts], hosts: [WorkHost(chip: HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#5b8def"), work: work)],
        state: state, thisMac: .current
    ).first
    #expect(machine != nil)
    #expect(machine?.waiting == 1 && machine?.failed == 2 && machine?.atWork == 1)
    if let machine {
        #expect(DashboardMachinesWords.workspaces(machine) == "3 workspaces, 1 needs you, 2 failed")
        #expect(DashboardMachinesWords.waiting(machine) == ["1 needs you", "2 failed"])
    }
    // As the status bar and the Needs you page count: questions only.
    #expect(state.all.filter { $0.status == .needsYou }.count == machine?.waiting)
}

/// How many times a test's room was read.
@MainActor
private final class A974Reads {
    var count = 0
}

/// The page's clock, which the test moves.
@MainActor
private final class A974Clock {
    var now = Date(timeIntervalSince1970: 1_794_493_380)
}

@MainActor @Test func a974_thisMacsRoomIsReadOnAppearingAndOnTheMinuteNotAtEachDraw() async throws {
    let bench = try A974Bench()
    let model = bench.dashboard.model
    let clock = A974Clock()
    let reads = A974Reads()
    let room = DashboardMachinesRoom(memoryUsed: 13 * 1_073_741_824, memoryTotal: 24 * 1_073_741_824, diskFree: 193_000_000_000, diskTotal: 494_000_000_000)
    let local = AppModel.MachineFacts(
        id: "this", name: "This Mac", isLocal: true, connection: .ready, reason: "", failed: false, build: "dev", os: "macos", workspaces: 0,
        canApprove: false)
    let source = DashboardMachinesSource(
        facts: { [local] }, hosts: { [] }, thisMac: .current,
        room: {
            reads.count += 1
            return room
        }, openMenu: { _, _ in }, canAddPhone: { false }, addPhone: { _ in }, addMachine: nil, openWorkspace: { _, _ in })
    DashboardMachinesSource.register(source, for: model)
    model.clock = { clock.now }
    model.refresh()
    bench.open(.machines)
    let first = reads.count
    #expect(first >= 1 && first <= 2, "read on appearing: \(first)")
    #expect(source.roomNow == room)
    // Draws, and a change of the state that is not the minute: no read.
    for _ in 0..<5 {
        model.chosenLead = "x\(UUID().uuidString)"
        bench.layout()
    }
    #expect(reads.count == first, "no read at a draw")
    // The page's minute moves: one read.
    clock.now = clock.now.addingTimeInterval(60)
    model.refresh()
    bench.layout()
    #expect(reads.count == first + 1)
    try bench.shot("machines-room.png")
    await bench.stop()
}
