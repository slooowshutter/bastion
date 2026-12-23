import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@Suite(.serialized) @MainActor
struct A4538PaletteDefaultsTests {
    private let host = "rec-box"
    private let workspace = BastionID.make()
    private let project = BastionID.make()
    private let other = BastionID.make()
    private var active: ProjectSettingsRef { .init(hostID: host, projectID: project) }
    private var remembered: ProjectSettingsRef { .init(hostID: host, projectID: other) }

    private func visit(_ check: @MainActor (AppModel, PaletteController, A927Window) async throws -> Void) async throws {
        let org = BastionID.make()
        let snapshot = BNHostSnapshot.with { state in
            state.organizations = [.with { $0.organizationID = org; $0.createdMs = 1; $0.name = "Company" }]
            state.projects = [project, other].map { id in
                .with {
                    $0.projectID = id; $0.name = "Alpine"; $0.kind = .git; $0.organizationID = org
                    $0.createdMs = 2; $0.settings.baseBranch = "main"
                }
            }
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.name = "Peak"; $0.createdMs = 3
                $0.state = .ready; $0.branch = "feature"
            }]
            state.agents = [.with { $0.agentID = "claude"; $0.name = "Claude"; $0.kind = .claude; $0.builtIn = true }]
        }
        let reads = Shared(0)
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .listModels: reads.change { $0 += 1 }
            case .createChat, .createWorkspace, .updateChat, .updateProject, .openAgentLogin:
                Issue.record("The palette should only change a local preference")
            default: break
            }
            return nil
        }) { app, dock in
            let owner = dock.controller
            let board = try #require(owner.dashboard)
            board.model.registeredApp = { [weak app] in app }
            let defaults = try #require(app.chat.defaults)
            app.chat.chatSettings = ChatSettings(defaults: defaults)
            try await a35Until("the paired snapshot") { ProjectPreferenceScope(active, app: app) != nil }
            app.work.show(workspaceID: workspace, onHost: host)
            owner.home.leave()
            dock.rootView.layoutSubtreeIfNeeded()
            ProjectsSource.of(app).choose(remembered)
            let window = try A927Window(source: nil, app: app)
            let bar = owner.palette
            defer { bar.close(); window.finish() }
            bar.pageModel = SettingsModel(style: bar.style, groups: [[.projects, .machines]])
            bar.pageModel?.app = app
            bar.announceConfirmation = { _, _ in }
            bar.openSettingsPage = { page, row in window.model.show(page: page, row: row) }
            let agent = try #require(app.hosts[host]?.work.agents.first)
            let source = try #require(ProjectModelSource(app.chat, host, agent: agent))
            let list = BNModelList.with { list in
                list.models = [.with { $0.id = "one"; $0.name = "One" }, .with { $0.id = "two"; $0.name = "Two" }]
                list.efforts = ["low", "high"]
            }
            app.chat.rememberModels(list, host: host, agent: agent.agentID, source: source)
            let before = reads.value
            try await check(app, bar, window)
            #expect(reads.value == before)
            #expect(owner.window?.isVisible == false && window.controller.window?.isVisible == false)
        }
    }

    @Test func a4538_modelAndEffortUseOnlyTheProjectInFront() async throws {
        try await visit { app, bar, window in
            let global = app.chat.chatSettings.value(of: .model)
            bar.open(">project new chat model", animated: false)
            let root = try #require(bar.items.first)
            #expect(root.detail == "Alpine · Box" && root.aside == .text("Use Chat settings"))
            bar.runSelected()
            #expect(bar.items.map(\.label) == ["Use Chat settings", "Claude default", "One · Claude", "Two · Claude"])
            bar.move(2)
            let editor = try #require(bar.card?.field.currentEditor() as? NSTextView)
            editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            #expect(!bar.isOpen && ProjectChatDefaults(active, app: app)?.choice == nil)
            bar.open(">project model", animated: false)
            bar.runSelected()
            bar.setText("two")
            bar.runSelected()
            #expect(!bar.isOpen && ProjectChatDefaults(active, app: app)?.choice?.model == "two")
            bar.open(">project effort", animated: false)
            bar.runSelected()
            #expect(bar.items.map(\.label) == ["Default", "Low", "High"])
            bar.move(-1)
            bar.runSelected()
            #expect(ProjectChatDefaults(active, app: app)?.choice?.effort == "high")
            #expect(ProjectChatDefaults(remembered, app: app)?.choice == nil)
            #expect(app.work.settingsProject == remembered && app.chat.chatSettings.value(of: .model) == global)
            bar.open(">project effort", animated: false)
            #expect(bar.items.first?.aside == .text("High"))
            bar.items.first?.gear?()
            #expect(!bar.isOpen && window.model.flash == "project.effort" && app.work.settingsProject == active)
            bar.open(">project model", animated: false)
            bar.runSelected()
            #expect(bar.items.filter(\.checked).map(\.label) == ["Two · Claude"])
            bar.items.first?.run()
            #expect(ProjectChatDefaults(active, app: app)?.choice == nil)
        }
    }

    @Test func a4538_staleAccountVisitDraftAndCacheCannotCommit() async throws {
        try await visit { app, bar, window in
            bar.open(">project model", animated: false)
            bar.runSelected()
            let choice = try #require(bar.items.last)
            let original = try #require(app.hosts[host])
            app.hosts[host]?.work.organizations[0].accounts = [.with {
                $0.accountID = BastionID.make(); $0.name = "new"; $0.agent = "claude"
            }]
            choice.run()
            #expect(bar.isOpen && ProjectChatDefaults(active, app: app)?.choice == nil)
            app.hosts[host] = original
            let panel = try #require(bar.owner?.workShell?.view.list as? WorkPanelView)
            let before = panel.sidebar.selectedWorkspaceID
            panel.sidebar.selectedWorkspaceID = BastionID.make()
            panel.sidebar.selectedWorkspaceID = before
            choice.run()
            #expect(bar.isOpen && ProjectChatDefaults(active, app: app)?.choice == nil)
            bar.close()
            try a927Typing(window, .baseBranch, "draft")
            try await a35Until("dirty project") { ProjectsSource.of(app).hasPendingEdits }
            bar.open(">project model", animated: false)
            let stale = try #require(bar.items.first)
            stale.run()
            stale.gear?()
            #expect(bar.step.isRoot && bar.isOpen && window.model.flash == nil && app.work.settingsProject == remembered)
            bar.close()
            try a927Typing(window, .baseBranch, "main")
            try await a35Until("the edit was undone") { !ProjectsSource.of(app).hasPendingEdits }
            bar.open(">project model", animated: false)
            bar.runSelected()
            let old = try #require(bar.items.last)
            app.chat.invalidateProjectModels(host)
            old.run()
            #expect(bar.isOpen && !bar.step.isRoot && ProjectChatDefaults(active, app: app)?.choice == nil)
        }
    }

    @Test func a4538_ambiguousOrPrivateNamesAndSignedOutAgentsAreNotOffered() async throws {
        try await visit { app, bar, _ in
            let list = BNModelList.with { list in
                list.models = [.with { $0.id = "one"; $0.name = "Same" }, .with { $0.id = "two"; $0.name = "SAME" },
                               .with { $0.id = "three"; $0.name = "mail@example.org" }]
            }
            let source = try #require(app.chat.part5.projectLists[host]?["claude"])
            app.chat.rememberModels(list, host: host, agent: "claude", source: source)
            bar.open(">project model", animated: false)
            bar.runSelected()
            #expect(bar.items.map(\.label) == ["Use Chat settings", "Claude default"])
            let old = try #require(bar.items.last)
            app.chat.part5.statuses[host] = ["claude": .with {
                $0.agentID = "claude"; $0.account = "a"; $0.found = true; $0.login = .loggedOut
            }]
            old.run()
            #expect(bar.isOpen && ProjectChatDefaults(active, app: app)?.choice == nil)
            bar.open(">project model", animated: false)
            #expect(!bar.items.contains { $0.key == "set:project.model" })
        }
    }

    @Test func a4538_machinesUseTheExistingPreferenceAndRejectReplacedPairs() async throws {
        try await visit { app, bar, window in
            bar.open(">machines run new workspaces", animated: false)
            bar.runSelected()
            #expect(bar.items.map(\.label) == ["Automatic", "Box"])
            let old = try #require(bar.items.last)
            let original = try #require(app.hosts[host])
            app.hosts[host]?.record.deviceID = BastionID.make()
            old.run()
            #expect(bar.isOpen && WorkspaceMachineDefault(app).saved == nil)
            app.hosts[host] = original
            bar.back()
            old.run()
            #expect(bar.step.isRoot && WorkspaceMachineDefault(app).saved == nil)
            bar.setText(">machines run new workspaces")
            bar.runSelected()
            bar.move(1)
            bar.runSelected()
            #expect(!bar.isOpen && WorkspaceMachineDefault(app).selected?.target.record.id == host)
            #expect(app.work.selectedWorkspaceID == workspace && app.work.settingsProject == remembered)
            bar.open(">machines run new workspaces", animated: false)
            #expect(bar.items.first?.aside == .text("Box"))
            bar.items.first?.gear?()
            #expect(!bar.isOpen && window.model.page == .machines && window.model.flash == "machines.newOn")
            bar.open(">machines run new workspaces", animated: false)
            bar.runSelected()
            #expect(bar.items.filter(\.checked).map(\.label) == ["Box"])
            bar.items.first?.run()
            #expect(!bar.isOpen && WorkspaceMachineDefault(app).saved == nil)
        }
    }
}
