import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4343Sidebar(
    _ test: @MainActor (AppModel, SidebarView, Shared<Int>, Shared<Bool>) async throws -> Void
) async throws {
    let owner = BastionID.make(), project = BastionID.make()
    let aliases = ["Blue", "Green", "Unavailable", "Duplicate", "Expired", "Password", "name@example.invalid", BastionID.make()]
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [.with {
        $0.organizationID = owner
        $0.name = "Studio"
        $0.createdMs = 1
        $0.accounts = aliases.map { alias in
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = alias }
        }
    }]
    snapshot.projects = [.with {
        $0.projectID = project; $0.name = "Notebook"; $0.organizationID = owner; $0.kind = .git; $0.createdMs = 2
    }]
    snapshot.workspaces = [a959Workspace(BastionID.make(), "Draft")]
    snapshot.workspaces[0].projectID = project
    let requests = Shared(0), cut = Shared(false)
    try await a2206Layout(.notion) {
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .usageQuery: return .usageReport(BNUsageReport())
            case .limitHistory:
                requests.change { $0 += 1 }
                let names = aliases + ["Duplicate", "Unassigned"]
                return .limitSamples(.with {
                    $0.cut = cut.value
                    $0.samples = names.map { name in
                        .with {
                            $0.account = name
                            $0.agent = "claude"
                            $0.standardWindow = UsageSummary.session
                            $0.tsMs = a959NowMs - 1
                            $0.resetsAtMs = name == "Expired" ? a959NowMs : a959NowMs + 1_000
                            if name != "Unavailable" { $0.usedPercent = name == "Blue" ? 0 : 44.9 }
                        }
                    }
                })
            default: return nil
            }
        }) { app, dock in
            try await a35Until("the in-memory owner's project") { app.work.sections.first?.id == owner }
            let model = try #require(dock.controller.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            if !app.work.isListOpen { app.work.toggleList() }
            dock.rootView.layoutSubtreeIfNeeded()
            let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
            #expect(sidebar.projectMenu().item(withTitle: "Accounts") == nil && requests.value == 0)
            app.usage.now = { a959Now }
            app.usage.show()
            try await a35Until("a complete summary") {
                app.usage.summarySource?.limitsComplete == true && app.usage.model?.isLoading == false
            }
            try await test(app, sidebar, requests, cut)
            #expect(dock.controller.window?.isVisible == false && dock.controller.window?.isKeyWindow == false)
        }
    }
}

@MainActor @Test func a4343_onlyCurrentAssignedFiveHourReadingsAppearBesideUnchangedProjectActions() async throws {
    try await a4343Sidebar { app, sidebar, requests, _ in
        let workspace = sidebar.selectedWorkspaceID
        let menu = sidebar.projectMenu()
        let readings = menu.items.filter { $0.identifier?.rawValue == SidebarID.accountUsage }
        try #require(readings.map(\.title) == ["Account Blue · 0% used", "Account Green · 45% used"])
        #expect(readings.allSatisfy { !$0.isEnabled && $0.action == nil && $0.representedObject == nil && $0.keyEquivalent.isEmpty })
        #expect(readings.first?.accessibilityLabel() == "Account Blue · 0% used, 5-hour window")
        #expect(menu.item(withTitle: "Accounts")?.isEnabled == false)
        #expect(menu.items.last?.identifier?.rawValue == SidebarID.manageProjects)
        #expect(menu.items.first?.title == "All projects (1)" && menu.items.first?.state == .on)
        let project = try #require(menu.items.firstIndex { $0.title == "Notebook · Studio (1)" })
        var opened = [SettingsPageID]()
        app.work.openSettings = { opened.append($0) }
        menu.performActionForItem(at: project)
        #expect(sidebar.selectedWorkspaceID == workspace && sidebar.projectID == sidebar.sections.first?.projects.first?.id)
        let filtered = sidebar.projectMenu()
        #expect(filtered.items[project].state == .on)
        filtered.performActionForItem(at: filtered.items.count - 1)
        #expect(opened == [.projects])
        #expect(requests.value == 1)
        AppearanceSettings.current.layout = .classic
        #expect(sidebar.projectMenu().item(withTitle: "Accounts") == nil)
    }
}

@MainActor @Test func a4343_replacedAmbiguousExpiredAndIncompleteSourcesRemoveTheWholeSection() async throws {
    try await a4343Sidebar { app, sidebar, requests, cut in
        @MainActor func shown() -> Bool { sidebar.projectMenu().item(withTitle: "Accounts") != nil }
        try #require(shown())
        let host = try #require(app.hosts["rec-box"])
        for change: (inout AppModel.Host) -> Void in [
            { $0.welcomeHostID = "another" },
            { $0.state.epoch = nil },
            { $0.work.organizations[0].organizationID = BastionID.make() },
            { $0.work.organizations[0].createdMs = a959NowMs },
            { $0.work.organizations[0].accounts[0].name = "Green" },
            { $0.work.organizations[0].accounts[0].name = "" },
            { $0.work.organizations[0].accounts.removeAll() },
        ] {
            var next = host
            change(&next)
            app.hosts["rec-box"] = next
            #expect(!shown())
            app.hosts["rec-box"] = host
        }
        let connection = sidebar.workspaceConnection
        sidebar.workspaceConnection = nil
        #expect(!shown())
        sidebar.workspaceConnection = connection
        let source = app.usage.host
        app.usage.host = { ("another", host.connection) }
        #expect(!shown())
        app.usage.host = source
        app.usage.now = { a959Now.addingTimeInterval(1) }
        #expect(!shown())
        app.usage.now = { a959Now }
        #expect(shown() && requests.value == 1)
        cut.value = true
        app.usage.show()
        try await a35Until("a cut limit report") { app.usage.summarySource?.limitsComplete == false }
        #expect(!shown() && requests.value == 2)
    }
}
