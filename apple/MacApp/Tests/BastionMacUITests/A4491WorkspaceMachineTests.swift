import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4491WorkspaceMachineTests {
    private let first = "rec-box"
    private let second = "rec-lab"
    private let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio"; $0.createdMs = 1 }

    private func project(_ kind: BNProjectKind = .git) -> BNProject {
        .with {
            $0.organizationID = owner.organizationID
            $0.projectID = BastionID.make()
            $0.kind = kind
            $0.createdMs = 2
            $0.name = "App"
        }
    }

    @Test func a4491_realMenuSavesAndClearsOnlyTheShownPair() async throws {
        try await withFixApp { app, _ in
            try await a35Until("Box is verified") { WorkspaceMachineDefault(app).choices.count == 2 }
            let window = try A927Window(source: nil, app: app)
            defer { window.finish() }
            window.model.page = .machines
            window.layout()
            let root = try window.root
            let menu = try a927Menu(root, "machines.newOn")
            #expect(menu.items.map(\.title) == ["Automatic", "Box"])
            #expect(menu.items.first?.state == .on && WorkspaceMachineDefault(app).saved == nil)
            menu.performActionForItem(at: 1)
            window.layout()
            let saved = WorkspaceMachineDefault(app)
            #expect(saved.selected?.target.record.id == first)
            #expect(saved.saved != first && saved.saved != "Box")
            menu.performActionForItem(at: 0)
            #expect(WorkspaceMachineDefault(app) == saved)
            let current = try a927Menu(root, "machines.newOn")
            #expect(current.items.last?.state == .on)
            current.performActionForItem(at: 0)
            window.layout()
            #expect(WorkspaceMachineDefault(app).saved == nil)
            let old = try a927Menu(root, "machines.newOn")
            window.model.query = "Box"
            window.layout()
            old.performActionForItem(at: 1)
            #expect(WorkspaceMachineDefault(app).saved == nil && find(root, "machines.newOn") == nil)
        }
    }

    @Test func a4491_preferredMacIsOnlyAnUnscopedDefault() async throws {
        let local = project()
        let snapshot = BNHostSnapshot.with { $0.organizations = [owner]; $0.projects = [local] }
        let remote = project()
        let lab = A3997Fixture(kind: "string")
        try await withFixApp(snapshot: snapshot) { app, dock in
            app.dialer = { _ in lab }
            var record = try #require(app.hosts[first]?.record)
            record.id = second
            record.firstHostID = lab.hostID
            try await app.addHost(record)
            try await a35Until("both same-name machines have verified snapshots") { WorkspaceMachineDefault(app).choices.count == 3 }
            app.hosts[second]?.work.organizations = [owner]
            app.hosts[second]?.work.projects = [project(.folder), remote]
            let picker = WorkspaceMachineDefault(app)
            #expect(picker.choices.map(\.label) == ["Automatic", "Box (rec-box)", "Box (rec-lab)"])
            let choice = try #require(picker.choices.last)
            try #require(picker.choose(choice.value, in: app))
            let saved = WorkspaceMachineDefault(app)
            let target = AgentsProject.ID(hostID: second, projectID: remote.projectID)
            #expect(saved.repositories(in: app).map(\.record) == [remote])
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
            dock.controller.showHome(nil)
            model.page = .overview
            dock.rootView.layoutSubtreeIfNeeded()
            let projects = HomeProjectSummary.make(hosts: app.work.hosts(), machines: [], rows: [])
            let localID = AgentsProject.ID(hostID: first, projectID: local.projectID)
            #expect(projects.first?.id == localID)
            #expect(WorkspaceMachineDefault.preferred(in: projects, model: model) == target)
            model.titleProject = localID
            #expect(WorkspaceMachineDefault.preferred(in: projects, model: model) == nil)
            #expect(model.titleProject == localID)
            model.titleProject = nil
            let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
            sidebar.filterProject(local.projectID, on: first)
            #expect(WorkspaceMachineDefault.preferred(in: projects, model: model) == nil)
            sidebar.filterProject(nil, on: first)
            app.hosts[second]?.connectionState = .disconnected
            #expect(WorkspaceMachineDefault(app).selected == nil)
            #expect(WorkspaceMachineDefault.preferred(in: projects, model: model) == nil)
            #expect(!saved.choose("", in: app))
            app.hosts[second]?.connectionState = .ready
            #expect(WorkspaceMachineDefault(app).selected?.target.record.id == second)
            app.hosts[second]?.record.firstHostID = nil
            #expect(WorkspaceMachineDefault(app).choices.count == 2)
            app.hosts[second]?.record.firstHostID = lab.hostID
            app.hosts[second]?.record.deviceID = BastionID.make()
            #expect(WorkspaceMachineDefault(app).selected == nil)
            #expect(saved.repositories(in: app).isEmpty)
            #expect(WorkspaceMachineDefault(app).choose("", in: app))
            #expect(WorkspaceMachineDefault(app).saved == nil)
        }
    }

    @Test func a4491_rechecksRepositoryAndVisitsReviewWithoutCreating() async throws {
        let records = [project(), project()]
        let snapshot = BNHostSnapshot.with { $0.organizations = [owner]; $0.projects = records }
        let sent = Shared(0)
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .createWorkspace, .createChat, .sendPrompt, .openTerminal: sent.change { $0 += 1 }
            default: break
            }
            return nil
        }) { app, dock in
            try await a35Until("both repositories") { app.hosts[first]?.work.projects.count == 2 }
            let picker = WorkspaceMachineDefault(app)
            let choice = try #require(picker.choices.last)
            try #require(picker.choose(choice.value, in: app))
            let saved = WorkspaceMachineDefault(app)
            let options = saved.repositories(in: app)
            try #require(options.count == 2)
            #expect(options[0].choice.label != options[1].choice.label)
            let target = options[1]
            let model = try #require(dock.controller.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            let window = try #require(dock.window)
            let original = try #require(app.hosts[first]?.work.projects)
            let index = try #require(original.firstIndex { $0.projectID == target.record.projectID })
            app.hosts[first]?.work.projects[index].createdMs += 1
            #expect(!saved.review(target, in: app, window: window))
            app.hosts[first]?.work.projects = original
            #expect(!saved.review(target, in: app, window: NSWindow()))
            #expect(!dock.controller.home.isOn && model.titleProject == nil)
            #expect(saved.review(target, in: app, window: window))
            #expect(dock.controller.home.isOn && model.page == .overview)
            #expect(model.titleProject == .init(hostID: first, projectID: target.record.projectID))
            #expect(app.work.creatingFromHome == nil && app.work.selected == nil && sent.value == 0)
        }
    }
}
