import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4504DashboardWorkspaceTests {
    private let id = "rec-box"

    private func mount(_ app: AppModel, _ dock: DockAppHost, layout: PageLayout) async throws
        -> (DashboardController, DashboardMachinesSource)
    {
        try await a35Until("the paired Mac is ready") { WorkspaceMachineDefault(app).machine(for: id) != nil }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        board.model.layout = { layout }
        let source = DashboardMachinesSource.app(app, room: { nil })
        DashboardMachinesSource.register(source, for: board.model)
        dock.controller.home.show(page: .machines)
        try await a35Until("Box in the Machines details panel") {
            board.view.layoutSubtreeIfNeeded()
            return source.load.state(for: id) == .closed
        }
        board.model.noteNeedsYouWindow(visible: true)
        return (board, source)
    }

    private func node(_ view: NSView, _ name: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        while let next = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == "dashboard.machines." + name { return next }
            nodes += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    @Test func a4504_mountedActionsAndSettingsStayInSyncWithoutStartingWork() async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
        for layout in PageLayout.allCases {
            let sent = Shared(0)
            try await withFixApp(answer: { command in
                switch command.body {
                case .createWorkspace, .createChat, .sendPrompt, .openTerminal, .readMachineLoad: sent.change { $0 += 1 }
                default: break
                }
                return nil
            }) { app, dock in
                let (board, _) = try await mount(app, dock, layout: layout)
                let view = board.view
                let settings = try A927Window(source: nil, app: app)
                defer { settings.finish() }
                settings.model.page = .machines
                settings.layout()
                let root = try settings.root
                let chosen = AgentsProject.ID(hostID: id, projectID: BastionID.make())
                board.model.titleProject = chosen
                let current = app.work.currentHostID
                let selected = app.work.selected
                for width in [360, 1160] {
                    view.frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: 2100)
                    try await a35Until("Automatic offers a local preference") { node(view, "prefer.rec-box") != nil }
                    #expect(node(view, "newWorkspaces.rec-box") == nil && node(view, "automatic") == nil)
                    let button = try #require(node(view, "prefer.rec-box"))
                    #expect(button.accessibilityLabel?() == "Run new workspaces on Box")
                    try #require(button.accessibilityPerformPress?() == true)
                    try await a35Until("the preferred card and details") {
                        node(view, "newWorkspaces.rec-box") != nil && node(view, "runHere.rec-box") != nil
                    }
                    let badge = try #require(node(view, "newWorkspaces.rec-box"))
                    // AppKit exposes static text through AXValue and buttons through AXLabel.
                    let value: (() -> Any?)? = badge.accessibilityValue
                    let text = value?() as? String ?? badge.accessibilityLabel?()
                    #expect(text == "New workspaces")
                    #expect(WorkspaceMachineDefault(app).selected?.target.record.id == id)
                    settings.layout()
                    let menu = try a927Menu(root, "machines.newOn")
                    #expect(menu.items.last?.state == .on)
                    menu.performActionForItem(at: 0)
                    settings.layout()
                    try await a35Until("Settings cleared the badge") {
                        node(view, "newWorkspaces.rec-box") == nil && node(view, "prefer.rec-box") != nil
                    }
                    let refreshed = try a927Menu(root, "machines.newOn")
                    refreshed.performActionForItem(at: 1)
                    try await a35Until("Settings restored the preferred card") {
                        node(view, "newWorkspaces.rec-box") != nil && node(view, "automatic") != nil
                    }
                    let clear = try #require(node(view, "automatic"))
                    #expect(clear.accessibilityLabel?() == "Automatic")
                    try #require(clear.accessibilityPerformPress?() == true)
                    try await a35Until("the Dashboard cleared the preference") { WorkspaceMachineDefault(app).saved == nil }
                    settings.layout()
                    let automatic = try a927Menu(root, "machines.newOn")
                    #expect(automatic.items.first?.state == .on)
                }
                #expect(board.model.titleProject == chosen && board.model.page == .machines)
                #expect(app.work.currentHostID == current && app.work.selected == selected)
                #expect(app.work.creatingFromHome == nil && sent.value == 0)
            }
        }
    }

    @Test func a4504_retainedControlsRequireVisibleCurrentVisitAndPair() async throws {
        try await withFixApp { app, dock in
            let (board, source) = try await mount(app, dock, layout: .classic)
            let original = try #require(app.hosts[id])
            let action = try #require(DashboardWorkspaceChoice(id, preference: WorkspaceMachineDefault(app), source: source))
            board.model.noteNeedsYouWindow(visible: false)
            #expect(!action.apply(in: source, automatic: false))
            board.model.noteNeedsYouWindow(visible: true)
            app.hosts[id]?.connectionState = .disconnected
            #expect(!action.apply(in: source, automatic: false))
            app.hosts[id] = original
            app.hosts[id]?.record.firstHostID = nil
            #expect(!action.apply(in: source, automatic: false))
            app.hosts[id] = original
            app.hosts[id]?.record.deviceID = BastionID.make()
            #expect(!action.apply(in: source, automatic: false))
            app.hosts[id] = original
            board.model.appRegistered()
            #expect(!action.apply(in: source, automatic: false))
            source.load.refresh()
            try await a35Until("the new connection generation") { source.load.state(for: id) == .closed }
            #expect(!action.apply(in: source, automatic: false))
            #expect(WorkspaceMachineDefault(app).saved == nil)

            let lab = A3997Fixture(kind: "string")
            app.dialer = { _ in lab }
            var record = original.record
            record.id = "rec-lab"
            record.firstHostID = lab.hostID
            try await app.addHost(record)
            try await a35Until("the second Box is verified") {
                WorkspaceMachineDefault(app).choices.count == 3 && source.verifiedHost("rec-lab") != nil
            }
            let picker = WorkspaceMachineDefault(app)
            let first = try #require(DashboardWorkspaceChoice(id, preference: picker, source: source))
            #expect(first.label == "Box (rec-box)")
            source.load.show(record.id, from: source)
            try await a35Until("the other Box is selected") { source.load.state(for: "rec-lab") == .closed }
            #expect(!first.apply(in: source, automatic: false))
            let second = try #require(DashboardWorkspaceChoice(record.id, preference: picker, source: source))
            #expect(second.label == "Box (rec-lab)")
            try #require(second.apply(in: source, automatic: false))
            let saved = WorkspaceMachineDefault(app)
            #expect(DashboardWorkspaceChoice.preferredID(saved, in: source) == record.id)
            let clear = try #require(DashboardWorkspaceChoice(record.id, preference: saved, source: source))
            app.hosts[record.id]?.connectionState = .disconnected
            #expect(DashboardWorkspaceChoice.preferredID(WorkspaceMachineDefault(app), in: source) == nil)
            #expect(!clear.apply(in: source, automatic: true))
            app.hosts[record.id]?.connectionState = .ready
            app.hosts[id]?.record.firstHostID = lab.hostID
            #expect(DashboardWorkspaceChoice.preferredID(WorkspaceMachineDefault(app), in: source) == nil)
            #expect(!clear.apply(in: source, automatic: true))
            app.hosts[id] = original
            app.hosts[record.id]?.record.deviceID = BastionID.make()
            #expect(DashboardWorkspaceChoice.preferredID(WorkspaceMachineDefault(app), in: source) == nil)
            #expect(!clear.apply(in: source, automatic: true))
            #expect(WorkspaceMachineDefault(app).saved == saved.saved)
        }
    }
}
