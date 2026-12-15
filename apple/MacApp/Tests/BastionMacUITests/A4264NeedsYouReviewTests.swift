import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a4264_needsYouReviewRequiresTheSameVisiblePageBranchAndLogin(_ layout: PageLayout) async throws {
    try await withFixApp { app, dock in
        let host = "rec-box"
        try await a35Until("the in-memory Mac") { app.hosts[host]?.state.epoch != nil }
        var state = WorkState()
        let organization = BastionID.make(), project = BastionID.make(), workspace = BastionID.make()
        state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio"; $0.gitLoginID = "team" }]
        state.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.name = "Notes"
            $0.kind = .git; $0.createdMs = 1; $0.originURL = "https://github.com/example/notes.git"
        }]
        var space = a959Workspace(workspace, "Notes")
        space.branch = "feature/caf\u{e9}"
        space.projectID = project
        state.workspaces = [space]
        state.progress[workspace] = a1712Progress(workspace, .readyToMerge, .you, next: "Verify")
        app.hosts[host]?.work = state
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { layout }
        let opened = Shared<[String]>([])
        var source = NeedsYouWorkSource.app(app)
        source.openWorkspace = { record, id in opened.change { $0.append(NeedsYouStageRow.key(record, id)) } }
        source.run = { _, _ in Issue.record("Navigation sent a command"); return nil }
        let work = NeedsYouWork(model: model, source: source)
        NeedsYouWork.register(work, for: model)
        dock.controller.home.show(page: .needsYou)
        model.refresh()
        @MainActor func rows() -> [OverviewShippingRow] {
            OverviewShippingRow.rows(in: model, work: work, on: .needsYou)
        }
        try await a923Until("the ready review on Needs you") {
            board.view.layoutSubtreeIfNeeded()
            return !board.view.visibleRect.isEmpty && rows().first?.title != nil
        }
        let drawn = try #require(rows().first)
        #expect(OverviewShippingRow.rows(in: model, work: work).isEmpty)
        let original = try #require(app.hosts[host])
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.workspaces[0].branch = "feature/cafe\u{301}" },
            { $0.work.organizations[0].gitLoginID = "another" },
            { $0.state.epoch = 2 }, { $0.connectionState = .disconnected }
        ] {
            var changed = original
            change(&changed)
            app.hosts[host] = changed
            drawn.open(in: model, work: work)
            #expect(opened.value.isEmpty)
            app.hosts[host] = original
        }
        let content = try #require(board.view.window?.contentView)
        let cover = NSView(frame: content.bounds)
        content.addSubview(cover)
        drawn.open(in: model, work: work)
        cover.removeFromSuperview()
        model.page = .agents
        #expect(rows().isEmpty)
        model.page = .needsYou
        drawn.open(in: model, work: work)
        #expect(opened.value.isEmpty)
        work.refresh()
        let fresh = try #require(rows().first)
        board.view.layoutSubtreeIfNeeded()
        fresh.open(in: model, work: work)
        #expect(opened.value == [NeedsYouStageRow.key(host, workspace)])
        #expect(dock.controller.window?.isVisible != true && dock.controller.window?.attachedSheet == nil)
    }
}
