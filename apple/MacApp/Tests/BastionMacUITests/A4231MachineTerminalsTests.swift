import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let a4231ID = "rec-box"

@MainActor private func a4231Scene(
    _ test: @MainActor (AppModel, DashboardModel, DashboardMachinesSource) async throws -> Void
) async throws {
    try await withFixApp { app, _ in
        try await a35Until("the in-memory Mac's snapshot") { app.hosts[a4231ID]?.state.epoch != nil }
        var space = a959Workspace(BastionID.make(), "Research")
        space.projectID = BastionID.make()
        app.hosts[a4231ID]?.work.projects = [.with { $0.projectID = space.projectID; $0.name = "Study"; $0.kind = .git; $0.createdMs = 1 }]
        app.hosts[a4231ID]?.work.workspaces = [space]
        app.hosts[a4231ID]?.state.terminals = [false, true].enumerated().map { index, running in
            var terminal = TerminalRecord(
                id: BastionID.make(), title: "Hidden title", folder: "Hidden folder", state: .running,
                epoch: 1, cols: 80, rows: 24, createdMs: UInt64(index + 2), restarts: 0,
                workspaceID: space.workspaceID, name: "Hidden name")
            terminal.foregroundCommand = running
            return terminal
        }
        let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
        model.page = .machines
        model.registeredApp = { [weak app] in app }
        let source = DashboardMachinesSource.app(app)
        DashboardMachinesSource.register(source, for: model)
        try await test(app, model, source)
    }
}

@MainActor @Test func a4231_coverageAndIdentityFollowOnlyTheVerifiedMachine() async throws {
    try await a4231Scene { app, model, source in
        let id = a4231ID
        let original = try #require(app.hosts[id])
        #expect(source.terminalReport(id) == nil)
        source.watch(true)
        defer { source.watch(false) }
        let report = try #require(source.terminalReport(id))
        #expect(report.complete && report.rows.count == 1)
        #expect(report.rows.first?.number == 2 && report.rows.first?.workspace == "Research")
        app.hosts[id]?.state.terminals[0].foregroundCommand = nil
        let partial = try #require(source.terminalReport(id))
        #expect(!partial.complete && partial.rows == report.rows)
        #expect(partial.summary.contains("partial") && !partial.summary.contains("1 terminal"))
        app.hosts[id]?.state.terminals[1].foregroundCommand = false
        #expect(source.terminalReport(id) == nil)
        app.hosts[id]?.state.terminals[1].foregroundCommand = true
        app.hosts[id]?.state.terminals[1].workspaceID = ""
        let home = try #require(source.terminalReport(id)?.rows.first)
        #expect(home.workspace == nil)
        for change: (inout AppModel.Host) -> Void in [
            { $0.connectionState = .disconnected },
            { $0.welcomeHostID = "another-host" },
            { $0.state.epoch = nil },
            { $0.state.clearTerminalActivity() },
            { $0.state.terminals.append(original.state.terminals[1]) },
            { $0.work.workspaces[0].moveID = "in-progress" },
            { $0.work.workspaces[0].createdMs = 10 },
        ] {
            var changed = original
            change(&changed)
            app.hosts[id] = changed
            #expect(source.terminalReport(id) == nil)
        }
        app.hosts[id] = original
        #expect(source.terminalReport(id) == report)
        model.page = .agents
        #expect(source.terminalReport(id) == nil)
    }
}

@MainActor private func a4231Words(_ view: NSView) -> String {
    view.layoutSubtreeIfNeeded()
    var pending = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    var words: [String] = []
    while let node = pending.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if let label = node.accessibilityLabel?() { words.append(label) }
        let value: (() -> Any?)? = node.accessibilityValue
        if let text = value?() as? String { words.append(text) }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return words.joined(separator: " ")
}

@MainActor @Test func a4231_narrowCardAndRowsRefreshWhenOnlyTheForegroundSampleChanges() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    try await a4231Scene { app, model, _ in
        let view = NSHostingView(rootView: DashboardMachinesPage(model: model))
        view.sizingOptions = []
        let window = host(view, size: NSSize(width: 360, height: 1900))
        defer { window.close() }
        try await a923Until("one running terminal on the card and in the details") {
            let words = a4231Words(view)
            return words.contains("1 terminal running a command at last check") && words.contains("Terminal 2") && words.contains("Running")
        }
        let words = a4231Words(view)
        #expect(!words.contains("Hidden") && !words.contains("Terminal 1"))
        app.hosts[a4231ID]?.state.terminals[1].foregroundCommand = false
        app.render()
        try await a923Until("the idle sample removes the row") {
            let words = a4231Words(view)
            return words.contains("No terminal commands running at last check") && !words.contains("Terminal 2")
        }
        app.hosts[a4231ID]?.state.clearTerminalActivity()
        app.render()
        try await a923Until("the old result disappears") { !a4231Words(view).contains("at last check") }
        #expect(!window.isVisible)
    }
}
