import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3139Progress(_ stage: BNWorkspaceStage, added: UInt32? = nil, removed: UInt32? = nil, url: String = "") -> BNWorkspaceProgress {
    .with { progress in
        progress.workspaceID = Fixture.chatWorkspaceID
        progress.stage = stage
        if let added { progress.linesAdded = added }
        if let removed { progress.linesRemoved = removed }
        progress.left = [
            .with { $0.id = "preview"; $0.url = "https://example.invalid/build/test/pull/999" },
            .with { $0.id = "pr_open"; $0.url = url },
        ]
    }
}

@MainActor private func a3139Sidebar() -> SidebarView {
    _ = NSApplication.shared
    let sidebar = SidebarView()
    sidebar.hostID = "host"
    sidebar.byOwner = true
    let workspace = WorkspaceRow(id: Fixture.chatWorkspaceID, name: "Header with a very long title", branch: "feature", status: .ready, detail: "", portBase: 0)
    let project = ProjectSection(id: "app", name: "App", isGit: true, rows: [workspace])
    sidebar.sections = [OrganizationSection(id: "o", name: "One", projects: [project])]
    sidebar.frame = NSRect(x: 0, y: 0, width: 360, height: 600)
    return sidebar
}

@MainActor @Test func a3139_countsPreserveUnknownAndZeroAndStatusStaysUnadorned() throws {
    let folds = SidebarFolds.current
    defer { SidebarFolds.current = folds }
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    let sidebar = a3139Sidebar()
    let id = Fixture.chatWorkspaceID
    let added = SidebarID.rowAdded(id), removed = SidebarID.rowRemoved(id)
    sidebar.layoutSubtreeIfNeeded()
    #expect(find(sidebar, added) == nil && find(sidebar, removed) == nil)
    sidebar.progress = [id: a3139Progress(.idea, added: 0, removed: 0)]
    sidebar.layoutSubtreeIfNeeded()
    #expect(text(sidebar, added) == "+0" && text(sidebar, removed) == "−0")
    sidebar.progress = [id: a3139Progress(.building, removed: 1)]
    sidebar.layoutSubtreeIfNeeded()
    #expect(find(sidebar, added) == nil && text(sidebar, removed) == "−1")
    let row = try #require(sidebar.block("r:" + id))
    #expect(row.accessibilityLabel()?.contains("1 line removed") == true)
    sidebar.progress = [id: a3139Progress(.inReview, added: 5630, removed: 4200, url: "https://example.invalid/org/app/pull/42")]
    sidebar.layoutSubtreeIfNeeded()
    #expect(text(sidebar, added) == "+5.6k" && text(sidebar, removed) == "−4.2k")
    let inReview = try #require(sidebar.block("r:" + id))
    #expect(inReview.toolTip?.contains("In review, #42") == true)
    #expect(inReview.accessibilityLabel()?.contains("pull request 42, 5630 lines added, 4200 lines removed") == true)
    sidebar.byOwner = false
    sidebar.layoutSubtreeIfNeeded()
    let status = try #require(sidebar.block("r:" + id))
    #expect(status.toolTip == "Header with a very long title, feature")
    #expect(find(status, added) == nil && find(status, removed) == nil && find(status, SidebarID.rowReview(id)) == nil)
}

@MainActor @Test func a3139_reviewUsesOnlyTheWorkspacesOwnReviewLink() throws {
    let sidebar = a3139Sidebar()
    let id = Fixture.chatWorkspaceID
    for stage: BNWorkspaceStage in [.inReview, .readyToMerge, .merged, .closed, .readyForPr, .building] {
        sidebar.progress = [id: a3139Progress(stage, url: "https://example.invalid/org/app/issues/123")]
        sidebar.layoutSubtreeIfNeeded()
        let row = try #require(sidebar.block("r:" + id))
        let review = stage == .inReview || stage == .readyToMerge
        #expect(isShown(row, SidebarID.rowReview(id)) == review)
        #expect(row.accessibilityLabel()?.contains("In review") == review)
        #expect(row.accessibilityLabel()?.contains("pull request") == false)
        #expect(row.toolTip?.contains("#") == false)
    }
}

@MainActor @Test func a3139_narrowLayoutsProtectChiefRetryAndTheName() throws {
    let sidebar = a3139Sidebar()
    let id = Fixture.chatWorkspaceID
    sidebar.progress = [id: a3139Progress(.readyToMerge, added: .max, removed: .max)]
    sidebar.retrying = [id]
    sidebar.levels = [id: .chiefDrafts]
    sidebar.agentDots = [id: .needsYou]
    sidebar.selectedWorkspaceID = id
    let seen = Seen<WorkspaceListAction>()
    sidebar.onAction = { seen.actions.append($0) }
    for width: CGFloat in [360, 228, 182, 360] {
        sidebar.frame.size.width = width
        sidebar.layoutSubtreeIfNeeded()
        let row = try #require(sidebar.block("r:" + id) as? SidebarWorkspaceRow)
        #expect(row.nameField.frame.width > 0)
        #expect(row.icon.mark?.accessibilityLabel() == "Needs you")
        #expect(isShown(row, ChiefID.rowMark(id)) && isShown(row, SidebarID.rowRetrying(id)))
        #expect(isShown(row, SidebarID.rowAdded(id)) == (width == 360))
        #expect(isShown(row, SidebarID.rowRemoved(id)) == (width == 360))
        let visible = row.subviews.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
        for view in visible { #expect(row.bounds.contains(view.frame)) }
        for (first, second) in zip(visible, visible.dropFirst()) { #expect(first.frame.maxX <= second.frame.minX) }
        #expect(row.accessibilityLabel()?.contains("Chief drafts") == true)
    }
    #expect(press(sidebar, SidebarID.row(id)))
    #expect(seen.actions == [.select(workspaceID: id)])
}

@MainActor @Test func a3139_sameWorkspaceIDOnDifferentHostsUsesTheVisibleHost() throws {
    let appearance = AppearanceSettings.current
    let folds = SidebarFolds.current
    defer {
        AppearanceSettings.current = appearance
        SidebarFolds.current = folds
    }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.showSidebarSample()
    let work = try #require(scene.controller.work)
    let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
    let sidebar = panel.sidebar
    let id = Fixture.chatWorkspaceID
    var hosts = work.hosts()
    let home = try #require(hosts.first { $0.chip.id == Fixture.workHostID })
    let other = try #require(hosts.firstIndex { $0.chip.id != Fixture.workHostID })
    hosts[other].work = home.work
    hosts[other].work.progress[id] = a3139Progress(.inReview, added: 4123, url: "https://example.invalid/org/app/pull/99")
    work.hosts = { hosts }
    sidebar.byOwner = true
    work.selectHost(hosts[other].chip.id)
    scene.controller.workShell?.render()
    scene.root.layoutSubtreeIfNeeded()
    #expect(sidebar.hostID == hosts[other].chip.id)
    #expect(text(sidebar, SidebarID.rowAdded(id)) == "+4.1k" && find(sidebar, SidebarID.rowRemoved(id)) == nil)
    #expect(find(sidebar, SidebarID.rowReview(id))?.toolTip == "In review, #99")
    work.selectHost(home.chip.id)
    scene.controller.workShell?.render()
    scene.root.layoutSubtreeIfNeeded()
    #expect(text(sidebar, SidebarID.rowAdded(id)) == "+26" && text(sidebar, SidebarID.rowRemoved(id)) == "−2")
    #expect(find(sidebar, SidebarID.rowReview(id)) == nil)
    for width: CGFloat in [228, 360] {
        let png = try Snapshotter.png(of: sidebar, size: NSSize(width: width, height: 800))
        Attachment.record(png, named: "a3139-\(Int(width)).png")
    }
}
