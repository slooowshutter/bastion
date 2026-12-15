import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let a3886Mac = "rec-box"

@MainActor private func a3886Scene(_ test: @MainActor (AppModel, DockAppHost, DashboardModel, AgentsProject.ID) throws -> Void) async throws {
    let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio"; $0.createdMs = 1 }
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.organizationID = owner.organizationID
        $0.createdMs = 2
        $0.kind = .git
        $0.name = "Scoreboard"
    }
    let snapshot = BNHostSnapshot.with { $0.organizations = [owner]; $0.projects = [project] }
    let writes = Shared(0)
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .checkAgent(let check):
            return .agentStatus(.with { $0.agentID = check.agentID; $0.found = true; $0.login = .loggedIn })
        case .createWorkspace, .createChat, .sendPrompt, .openTerminal:
            writes.change { $0 += 1 }
            return nil
        default: return nil
        }
    }) { app, dock in
        let setup = app.getStarted
        try await a35Until("the sole repository") { app.hosts[a3886Mac]?.work.projects == [project] }
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        setup.send(.choose(machineID: a3886Mac))
        try await a35Until("setup has checked tools") {
            setup.model.facts.tools[.claude]?.isReady == true && setup.model.facts.tools[.codex]?.isReady == true
        }
        app.startFirstAgent()
        #expect(setup.isOpen && setup.model.progress.current == .project)
        dock.openGetStarted(setup.panel, alone: true)
        dock.window?.setContentSize(NSSize(width: 1060, height: 760))
        dock.rootView.layoutSubtreeIfNeeded()
        try test(app, dock, model, .init(hostID: a3886Mac, projectID: project.projectID))
        #expect(writes.value == 0 && app.work.selected == nil)
    }
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a3886_startWithNoWorkspaceOffersTheExactProjectInHome(_ layout: PageLayout) async throws {
    try await a3886Scene { app, dock, model, id in
        model.layout = { layout }
        let view = app.getStarted.view
        let choice = try #require(find(view, GetStartedID.firstWorkspace) as? GSChoice)
        #expect(shownText(choice).contains("Scoreboard") && shownText(choice).contains("Box"))
        #expect(find(view, GetStartedID.clone) != nil && find(view, GetStartedID.openFolder) != nil)
        #expect(!dock.controller.home.isOn && model.titleProject == nil)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size), named: "a3886-\(layout.rawValue).png")
        choice.onPress?()
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(dock.controller.home.isOn && model.titleProject == id)
        #expect(model.page == .overview && model.layout() == layout)
        #expect(app.getStarted.isOpen && app.work.creatingFromHome == nil && app.work.sheet == nil)
    }
}

@MainActor @Test func a3886_replacedProjectHiddenVisitAndSheetCannotNavigate() async throws {
    try await a3886Scene { app, dock, model, _ in
        let setup = app.getStarted
        let initial = try #require(find(setup.view, GetStartedID.firstWorkspace) as? GSChoice)
        let original = try #require(app.hosts[a3886Mac])
        defer { app.hosts[a3886Mac] = original }
        app.hosts[a3886Mac]?.work.projects[0].createdMs += 1
        initial.onPress?()
        #expect(!dock.controller.home.isOn && model.titleProject == nil)
        setup.refresh()
        app.hosts[a3886Mac] = original
        setup.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        initial.onPress?()
        #expect(!dock.controller.home.isOn)
        let choice = try #require(find(setup.view, GetStartedID.firstWorkspace) as? GSChoice)
        #expect(choice !== initial)
        app.work.open(.addProject(AddProjectModel()), onHost: a3886Mac)
        choice.onPress?()
        #expect(!dock.controller.home.isOn)
        app.work.send(AddProjectAction.cancel)
        dock.closeGetStarted()
        choice.onPress?()
        #expect(!dock.controller.home.isOn && model.titleProject == nil)
    }
}

@MainActor @Test func a3886_disconnectedAmbiguousArchivedAndFolderProjectsDoNotOfferCreation() async throws {
    try await a3886Scene { app, dock, model, id in
        let setup = app.getStarted
        let original = try #require(app.hosts[a3886Mac])
        defer { app.hosts[a3886Mac] = original }
        @MainActor func unavailable(_ host: AppModel.Host) throws {
            app.hosts[a3886Mac] = original
            setup.refresh()
            dock.rootView.layoutSubtreeIfNeeded()
            let stale = try #require(find(setup.view, GetStartedID.firstWorkspace) as? GSChoice)
            app.hosts[a3886Mac] = host
            stale.onPress?()
            #expect(!dock.controller.home.isOn && model.titleProject == nil)
            setup.refresh()
            #expect(find(setup.view, GetStartedID.firstWorkspace) == nil)
        }
        var host = original
        host.connectionState = .disconnected
        try unavailable(host)
        host = original
        host.work.projects.append(original.work.projects[0])
        try unavailable(host)
        host = original
        host.work.organizations.append(original.work.organizations[0])
        try unavailable(host)
        host = original
        host.work.workspaces = [.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = id.projectID
            $0.state = .archived
        }]
        try unavailable(host)
        host = original
        host.work.projects[0].kind = .folder
        try unavailable(host)
        // The user explicitly chose the remote. Its local fallback must never inherit the action.
        host = original
        host.record.endpoint = .local(socketPath: "fixture")
        host.record.firstHostID = nil
        app.hosts[a3886Mac] = host
        let machines = setup.source.machines
        defer { setup.source.machines = machines }
        let local = GetStartedFacts.Machine(id: a3886Mac, name: host.record.name, isLocal: true, isReady: true)
        setup.source.machines = { [local, .init(id: "remote", name: "Studio", isLocal: false, isReady: false)] }
        setup.send(.choose(machineID: "remote"))
        setup.source.machines = { [local] }
        #expect(setup.model.chosen?.id == a3886Mac && setup.model.progress.chosenMachine == "remote")
        #expect(find(setup.view, GetStartedID.firstWorkspace) == nil)
        setup.send(.choose(machineID: a3886Mac))
        #expect(find(setup.view, GetStartedID.firstWorkspace) != nil)
    }
}
