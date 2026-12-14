import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3791Spaces {
    let first = BastionID.make()
    let second = BastionID.make()
    var snapshot: BNHostSnapshot {
        let organization = BastionID.make()
        let project = BastionID.make()
        var source = BNHostSnapshot()
        source.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        source.projects = [.with {
            $0.organizationID = organization
            $0.projectID = project
            $0.name = "Invoices"
            $0.kind = .folder
        }]
        source.workspaces = [first, second].map { id in
            .with {
                $0.workspaceID = id
                $0.projectID = project
                $0.name = id == first ? "Billing" : "Exports"
                $0.state = .ready
                $0.createdMs = 1_794_493_380_000
            }
        }
        return source
    }
}

@MainActor private func a3791Store(
    _ layout: PageLayout, test: (A3791Spaces, DockStore, DockAppHost, (String) -> Void) throws -> Void
) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let previous = AppearanceSettings.current
    let folds = SidebarFolds.current
    defer {
        AppearanceSettings.current = previous
        SidebarFolds.current = folds
        Theme.style = Theme.defaultStyle
        do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
    }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = layout
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())

    let store = DockStore(directory: folder)
    let host = DockAppHost(style: StyleModel(defaults: MemoryDefaults()), store: store)
    defer { host.controller.close() }
    let work = WorkController(shell: host)
    let chat = ChatController(shell: host, defaults: MemoryDefaults())
    let review = ReviewController(shell: host)
    let spaces = A3791Spaces()
    let source = spaces.snapshot
    var state = WorkState()
    state.organizations = source.organizations
    state.projects = source.projects
    state.workspaces = source.workspaces
    let machine = WorkHost(chip: HostChip(id: "desk", name: "Desktop", shortName: "Desk", colorHex: ""), work: state)
    work.hosts = { return [machine] }
    chat.hosts = work.hosts
    review.hosts = work.hosts
    chat.selection = { [weak work] in work?.selected }
    review.selection = chat.selection
    host.join(work: work, chat: chat, review: review, terminalView: { _ in nil }, closeTerminal: { _ in })
    let model = host.model
    try test(spaces, store, host) { id in
        work.show(workspaceID: id, onHost: machine.chip.id)
        host.model = model
        host.rootView.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func a3791_newNotionFeedsAreInactiveAndAClosureSurvivesUntilReset() throws {
    try a3791Store(.notion) { spaces, store, host, select in
        let id = WorkspaceFeedPanel.id
        let dock = host.dockView
        select(spaces.first)
        let tools = try #require(dock.model.group(holding: id))
        #expect(tools.tabs == ["changes", "files", "checks", id, "search", DockProjectTab.id])
        #expect(tools.active == "changes")
        #expect(dock.panel(id)?.glyph == .history)
        let panel = host.controller.feed
        panel.follow()
        #expect(panel.feed == nil && panel.figures.display == nil)
        #expect(store.load(workspace: spaces.first) == nil)
        dock.change { $0.activate(id) }
        #expect(panel.feed?.key.workspaceID == spaces.first)
        dock.change { $0.close(id) }
        let closed = dock.model
        #expect(panel.feed == nil && store.load(workspace: spaces.first) == closed)
        select(spaces.second)
        #expect(dock.model.group(holding: id)?.active == "changes" && panel.feed == nil)
        select(spaces.first)
        #expect(dock.model == closed && dock.model.group(holding: id) == nil)
        dock.reset()
        #expect(dock.model.group(holding: id)?.tabs == tools.tabs && panel.feed == nil)
        dock.change { $0.activate(id) }
        let view = try #require(dock.panel(id)?.view)
        #expect(view.window === host.window && panel.feed?.key.workspaceID == spaces.first)
        panel.open()
        #expect(dock.panel(id)?.view === view && dock.panels.count(where: { $0.id == id }) == 1)
    }
}

@MainActor @Test func a3791_oldNotionLayoutsKeepTheirOrderAndActiveChoice() throws {
    try a3791Store(.notion) { spaces, store, host, select in
        let dock = host.dockView
        let id = WorkspaceFeedPanel.id
        let saved = DockLayout.standard(left: ["workspaces"], middle: ["search", "files"], right: ["checks", "changes"], bottom: [])
        try store.save(saved, workspace: spaces.first)
        select(spaces.first)
        #expect(dock.model == saved && store.load(workspace: spaces.first) == saved)
        #expect(host.controller.feed.feed == nil)
        host.controller.feed.open()
        #expect(dock.model.group(holding: "search")?.active == id)
        #expect(dock.model.panels.count(where: { $0 == id }) == 1)
    }
}

@MainActor @Test func a3791_aColdSavedFeedRestoresInPlaceAndNeverFollowsIntoAnotherWorkspace() throws {
    for layout in [PageLayout.classic, .notion] {
        try a3791Store(layout) { spaces, store, host, select in
            let dock = host.dockView
            let id = WorkspaceFeedPanel.id
            let saved = DockLayout.standard(left: ["workspaces", id], middle: ["search"], right: ["changes"], bottom: [])
            var front = saved
            front.activate(id)
            try store.save(front, workspace: spaces.first)
            try store.save(saved, workspace: spaces.second)
            select(spaces.first)
            let panel = host.controller.feed
            #expect(dock.model == front && panel.feed?.key.workspaceID == spaces.first)
            let old = try #require(dock.panel(id)?.view)
            select(spaces.second)
            #expect(dock.model == saved && panel.feed == nil && old.window == nil)
            dock.change { $0.activate(id) }
            #expect(panel.feed?.key.workspaceID == spaces.second)
            dock.change { $0.close(id) }
            select(spaces.first)
            #expect(dock.model == front && panel.feed?.key.workspaceID == spaces.first)
            #expect(dock.panel(id)?.view !== old)
            if layout == .classic {
                dock.reset()
                #expect(dock.model.group(holding: id) == nil && dock.panel(id) == nil)
            }
        }
    }
}

@MainActor @Test func a3791_foregroundOnlyFeedReopensFromPlusWithoutQueryingUsage() async throws {
    let spaces = A3791Spaces()
    let checks = Shared(0)
    try await withFixApp(snapshot: spaces.snapshot, answer: { command in
        if case .usageQuery(let query) = command.body, query.groupBy == [.workspace, .turn] {
            checks.change { $0 += 1 }
        }
        return nil
    }) { app, host in
        try await a35Until("the invoices workspace") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        let previous = AppearanceSettings.current
        defer { AppearanceSettings.current = previous }
        AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
        AppearanceSettings.current.layout = .notion
        let shown = Shared(false)
        let dock = host.dockView
        let id = WorkspaceFeedPanel.id
        let panel = host.controller.feed
        panel.attach(app, visibility: { _ in shown.value })
        let target = app.work.selectedWorkspaceID == spaces.second ? spaces.first : spaces.second
        app.work.show(workspaceID: target, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        dock.change { $0.activate(id) }
        panel.follow()
        #expect(panel.feed == nil && panel.figures.display == nil)
        shown.value = true
        let window = try #require(host.window)
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(panel.visible && panel.feed?.key.workspaceID == target)
        let side = try #require(dock.model.group(holding: DockWorkShell.panelID))
        let group = try #require(dock.groupView(side.id))
        let old = group.plusMenu()
        dock.change { $0.close(id) }
        func choose(_ menu: NSMenu) throws {
            let item = try #require(menu.items.first { $0.identifier == DockPlusID.feed })
            menu.performActionForItem(at: menu.index(of: item))
        }
        try choose(old)
        #expect(dock.model.group(holding: id) == nil)
        try choose(group.plusMenu())
        #expect(dock.model.group(side.id)?.active == id && panel.feed?.key == app.review.key)
        #expect(dock.panels.count(where: { $0.id == id }) == 1 && checks.value == 0)
    }
}
