import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct ProjectLinkScene25 {
    let fixture: FixtureDock
    let tab: DockProjectTab
    var bar: PaletteController { fixture.dock.controller.palette }
    var page: DockProjectSettings { tab.content }
    var view: NSView { page.view }

    func change(_ edit: (inout BNProject) -> Void) throws {
        let selection = try #require(fixture.work.selected)
        var hosts = fixture.work.hosts()
        let host = try #require(hosts.firstIndex { $0.chip.id == selection.hostID })
        let project = try #require(hosts[host].work.projects.firstIndex { $0.projectID == selection.workspace.projectID })
        edit(&hosts[host].work.projects[project])
        fixture.work.hosts = { [hosts] in hosts }
        fixture.chat.hosts = fixture.work.hosts
        tab.refresh()
        fixture.root.layoutSubtreeIfNeeded()
    }

    func enter(_ destination: String, _ section: DockProjectSection, row: ProjectsRow? = nil) throws {
        let before = page.highlight?.ring.start
        bar.open("/?show=project:" + destination, animated: false)
        try #require(bar.items.map(\.label) == ["Open Project settings · " + (row?.label ?? section.rawValue)])
        #expect(page.highlight?.ring.start == before)
        let responder = try #require(fixture.dock.window?.firstResponder)
        responder.keyDown(with: try #require(keyEvent("\r", code: returnKeyCode)))
        fixture.root.layoutSubtreeIfNeeded()
        #expect(!bar.isOpen && fixture.view.model.group(holding: DockProjectTab.id)?.active == DockProjectTab.id)
        let highlight = try #require(page.highlight)
        #expect(page.section == section && highlight.row == row)
        #expect(highlight.ring.start != before && highlight.ring.moves == Motion.moves)
    }
}

@MainActor private func withProject25(_ check: @MainActor (ProjectLinkScene25) async throws -> Void) async throws {
    let settings = AppearanceSettings.current
    let folds = SidebarFolds.current
    let previous = Theme.style
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.motion = .less
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    defer {
        AppearanceSettings.current = settings
        SidebarFolds.current = folds
        Theme.style = previous
    }
    let wire = A923Host()
    let connection = try await a923Connect(wire)
    do {
        // Keep the wire dedicated to these links. The sidebar otherwise starts
        // an independent icon lookup for every project during its first draw.
        var state = Fixture.workState()
        for index in state.projects.indices { state.projects[index].icon.lookedMs = 1 }
        let fixture = try FixtureDock(model: Fixture.shellModel(), state: state, defaults: MemoryDefaults())
        fixture.work.railClick(Fixture.workspaceID)
        fixture.show(nil)
        fixture.root.layoutSubtreeIfNeeded()
        defer { fixture.dock.window?.close() }
        fixture.work.connection = { $0 == Fixture.workHostID ? connection : nil }
        fixture.chat.connection = fixture.work.connection
        let tab = try #require(fixture.dock.controller.projectTab)
        let scene = ProjectLinkScene25(fixture: fixture, tab: tab)
        try scene.change { $0.settings.setupCommand = "local setup" }
        let recent = scene.bar.recentCommands
        let commands = await wire.commands.count
        try await check(scene)
        #expect(scene.bar.recentCommands == recent)
        let received = await wire.commands.count
        #expect(received == commands)
        #expect(fixture.work.sheet == nil && !fixture.chat.hasSheet)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a4025_returnHighlightsOnlyTheExplicitSectionOrMatchingProjectRow() async throws {
    try await withProject25 { scene in
        for section in DockProjectSection.allCases {
            try scene.enter(section.rawValue.lowercased(), section)
        }
        let rows: [(String, DockProjectSection, ProjectsRow)] = [
            ("baseBranch", .general, .baseBranch), ("branchPrefix", .general, .branchPrefix),
            ("copy", .general, .copyList), ("shared", .general, .sharedFolders),
            ("setup", .scripts, .setupCommand), ("setupAuto", .scripts, .approveSetup),
            ("rebuildable", .scripts, .rebuildable)
        ]
        for (name, section, row) in rows {
            try scene.enter("project." + name, section, row: row)
        }
        scene.page.choose(.general)
        #expect(scene.page.highlight == nil)
        AppearanceSettings.current.motion = .full
        try scene.enter("scripts", .scripts)
        let start = scene.page.highlight?.ring.start
        // FixtureDock shares a style suite with other windows. A preview exercises
        // the same redraw without persisting the choice into their next visit.
        let style = scene.fixture.style
        let preview = style.beginPreview()
        defer { style.endPreview(preview) }
        let next = style.settings.themeID == "clay" ? "graphite" : "clay"
        style.preview(.preset, value: next, id: preview)
        #expect(style.settings.themeID == next)
        #expect(scene.page.highlight?.ring.start == start)
        scene.fixture.view.change { $0.close(DockProjectTab.id) }
        #expect(scene.page.highlight == nil)
    }
}

@MainActor private func scroll25(_ view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    for child in view.subviews {
        if let scroll = scroll25(child) { return scroll }
    }
    return nil
}

@MainActor @Test func a4025_repeatedRowLinksRevealTheRowWithAStillRingAndClearAtExpiry() async throws {
    try await withProject25 { scene in
        try scene.enter("general", .general)
        let view = scene.view
        view.frame = NSRect(x: 0, y: 0, width: 310, height: 165)
        view.layoutSubtreeIfNeeded()
        let scroll = try #require(scroll25(view))
        for _ in 0..<2 {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            #expect(scroll.contentView.bounds.minY == 0)
            try scene.enter("project.branchPrefix", .general, row: .branchPrefix)
            try await a923Until("the requested row is visible again") {
                view.layoutSubtreeIfNeeded()
                return scroll.contentView.bounds.minY > 0
            }
        }
        #expect(scene.page.highlight?.ring.moves == false)
        let accent = scene.fixture.style.tokens.accent.color()
        let lit = try Snapshotter.png(of: view, size: view.bounds.size, scale: 1)
        Attachment.record(lit, named: "a4025-branch-prefix.png")
        try await a923Until("the project highlight expires") { scene.page.highlight == nil }
        view.layoutSubtreeIfNeeded()
        let normal = try Snapshotter.png(of: view, size: view.bounds.size, scale: 1)
        #expect(pixelCount(in: lit, near: accent) > pixelCount(in: normal, near: accent))
        #expect(scroll.contentView.bounds.minY > 0 && scene.page.section == .general)
    }
}

@MainActor @Test func a4025_wrongOrUnavailableTargetsNeverLightOrOpenAnotherRow() async throws {
    try await withProject25 { scene in
        let bar = scene.bar
        let before = scene.fixture.view.model
        for invalid in ["project.check", "project.copyList", "project.setup.", "project.BaseBranch", "project.shared/other"] {
            bar.open("?show=project:" + invalid, animated: false)
            #expect(bar.items.isEmpty && bar.note != nil && !bar.waitingForFiles)
            bar.runSelected()
            #expect(bar.isOpen && scene.page.highlight == nil)
        }
        bar.open("?show=project:project.setupAuto", animated: false)
        let old = try #require(bar.items.first)
        try scene.change { $0.settings.setupCommand = "" }
        old.run()
        #expect(bar.isOpen && scene.page.highlight == nil)
        bar.open("?show=project:project.setupAuto", animated: false)
        #expect(bar.items.isEmpty)
        try scene.change { $0.settings.baseBranch = "/hidden" }
        bar.open("?show=project:project.baseBranch", animated: false)
        #expect(bar.items.isEmpty)
        try scene.change { $0.settingsSource = .fileBroken }
        bar.open("?show=project:project.copy", animated: false)
        #expect(bar.items.isEmpty && scene.fixture.view.model == before)
        bar.close()
        try scene.change { $0.settingsSource = .engine }
        try scene.enter("project.copy", .general, row: .copyList)
        scene.fixture.work.connection = { _ in nil }
        scene.tab.refresh()
        #expect(scene.page.highlight == nil)
    }
}
