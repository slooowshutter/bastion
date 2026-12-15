import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct A4153Scene {
    let app: AppModel
    let dock: DockAppHost
    let board: DashboardController
    let work: NeedsYouWork
    let opened: Shared<[String]>
    var model: DashboardModel { board.model }
    var rows: [OverviewShippingRow] { OverviewShippingRow.rows(in: model, work: work) }

    func node(_ id: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = [ObjectIdentifier: AnyObject]()
        while let node = pending.popLast() {
            guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func text(_ id: String) -> String {
        guard let item = node(id) else { return "" }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?() ?? ""
    }

    static func visit(width: CGFloat = 1100, _ check: @MainActor (Self) async throws -> Void) async throws {
        let kit: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = kit.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
        try await withFixApp { app, dock in
            try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.state.epoch != nil }
            let organization = BastionID.make(), project = BastionID.make()
            var state = WorkState()
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio"; $0.gitLoginID = "team" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.name = "Notes"
                $0.kind = .git; $0.createdMs = 1; $0.originURL = "https://github.com/example/notes.git"
            }]
            for stage in [BNWorkspaceStage.readyToMerge, .readyForPr, .inReview, .building, .merged] {
                let name = NeedsYouStageWords.name(stage)
                var space = a959Workspace(BastionID.make(), name)
                space.branch = "feature/ship-\(stage.rawValue)"
                space.projectID = project
                state.workspaces.append(space)
                state.progress[space.workspaceID] = a1712Progress(space.workspaceID, stage, .you, next: "Verify \(name)")
            }
            app.hosts["rec-box"]?.work = state
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { .classic }
            let opened = Shared<[String]>([])
            var source = NeedsYouWorkSource.app(app)
            source.openWorkspace = { host, workspace in opened.change { $0.append(NeedsYouStageRow.key(host, workspace)) } }
            source.run = { _, _ in Issue.record("Overview sent a command"); return nil }
            let work = NeedsYouWork(model: model, source: source)
            NeedsYouWork.register(work, for: model)
            dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
            dock.controller.home.show(page: .overview)
            model.refresh()
            board.view.frame.size.width = width
            let scene = Self(app: app, dock: dock, board: board, work: work, opened: opened)
            try await a923Until("Ready to ship on the hidden Overview") { scene.node("overview.shipping") != nil }
            #expect(opened.value.isEmpty && model.needsYouPageCount == 0)
            try await check(scene)
            #expect(dock.controller.window?.isVisible != true && dock.controller.window?.attachedSheet == nil)
        }
    }
}

@MainActor @Test(arguments: [false, true])
func a4153_showsOnlyShipStagesAndOpensJustTheChosenReview(_ wide: Bool) async throws {
    try await A4153Scene.visit(width: wide ? 1100 : 380) { scene in
        let rows = scene.rows
        try #require(rows.map { $0.row.progress.stage } == [.readyToMerge, .readyForPr, .inReview])
        #expect(rows.map(\.title) == ["Review merge…", "Create PR…", nil])
        for item in rows {
            let branch = scene.text("overview.shipping.branch.\(item.id)")
            #expect(branch.contains("Box") && branch.contains("Notes") && branch.contains(item.selection.workspace.branch))
            #expect(scene.text("overview.shipping.stage.\(item.id)").contains(item.row.progress.next))
            let action = scene.node("overview.shipping.review.\(item.id)")
            if let title = item.title {
                let frame = try #require(action?.accessibilityFrame?())
                #expect(action?.accessibilityLabel?()?.contains(title) == true)
                #expect(frame.width > 0 && frame.width <= scene.board.view.bounds.width)
            } else {
                #expect(action == nil)
                item.open(in: scene.model, work: scene.work)
            }
        }
        #expect(scene.opened.value.isEmpty)
        let chosen = rows[wide ? 0 : 1]
        try #require(scene.node("overview.shipping.review.\(chosen.id)")?.accessibilityPerformPress?() == true)
        try await a923Until("the exact review destination") { scene.opened.value == [chosen.id] }
        #expect(scene.model.needsYouPageCount == 0)
    }
}

@MainActor @Test func a4153_hostLoginBranchAndProgressMustStillMatchTheDrawnRow() async throws {
    try await A4153Scene.visit { scene in
        let original = try #require(scene.app.hosts["rec-box"])
        let item = try #require(scene.rows.first)
        let workspace = item.row.workspaceID
        try #require(item.title != nil)
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.workspaces[0].branch += "-other" }, { $0.work.workspaces[0].createdMs += 1 },
            { $0.work.workspaces[0].state = .moving }, { $0.work.workspaces[0].moveID = "moving" },
            { $0.work.projects[0].createdMs += 1 }, { $0.work.projects[0].originURL = "" },
            { $0.work.organizations[0].gitLoginID = "another" }, { $0.work.organizations[0].gitLoginID = "" },
            { $0.work.progress[workspace]?.stage = .inReview }, { $0.work.progress[workspace]?.updatedMs += 1 },
            { $0.connectionState = .disconnected }, { $0.welcomeHostID = "other" }, { $0.state.epoch = 2 },
        ] {
            var changed = original
            change(&changed)
            scene.app.hosts["rec-box"] = changed
            item.open(in: scene.model, work: scene.work)
            scene.app.hosts["rec-box"] = original
        }
        scene.app.hosts["rec-box"]?.work.organizations[0].gitLoginID = ""
        scene.work.refresh()
        #expect(scene.rows.count == 3 && scene.rows.allSatisfy { $0.title == nil })
        try await a923Until("no action without a GitHub login") {
            scene.node("overview.shipping.review.\(item.id)") == nil
        }
        #expect(scene.opened.value.isEmpty && scene.model.needsYouPageCount == 0)
    }
}

@MainActor @Test func a4153_oldFiltersPageCoverSourceAndPlacementCannotNavigate() async throws {
    try await A4153Scene.visit { scene in
        let model = scene.model
        let item = try #require(scene.rows.first)
        let content = try #require(scene.board.view.window?.contentView)
        let overlay = NSView(frame: content.bounds)
        content.addSubview(overlay)
        item.open(in: model, work: scene.work)
        overlay.removeFromSuperview()
        model.filter = .running
        try await a923Until("a filtered Overview") { scene.node("overview.shipping") == nil }
        model.filter = .all
        item.open(in: model, work: scene.work)
        let before = try #require(scene.rows.first)
        model.page = .agents
        #expect(scene.rows.isEmpty)
        model.page = .overview
        before.open(in: model, work: scene.work)
        model.layout = { .notion }
        #expect(scene.rows.isEmpty)
        model.layout = { .classic }
        model.titleProject = .init(hostID: "rec-box", projectID: item.selection.workspace.projectID)
        #expect(scene.rows.isEmpty)
        model.titleProject = nil
        let current = try #require(scene.rows.first)
        let replacement = NeedsYouWork(model: model, source: scene.work.source)
        NeedsYouWork.register(replacement, for: model)
        current.open(in: model, work: scene.work)
        current.open(in: model, work: replacement)
        NeedsYouWork.register(scene.work, for: model)
        scene.dock.controller.home.leave()
        scene.dock.controller.openDashboard(page: .overview, alone: true)
        scene.dock.rootView.layoutSubtreeIfNeeded()
        current.open(in: model, work: scene.work)
        #expect(scene.opened.value.isEmpty)
    }
}
