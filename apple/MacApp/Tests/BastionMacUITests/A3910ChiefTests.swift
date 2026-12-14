import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3910Snapshot() -> BNHostSnapshot {
    let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio" }
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.name = "Chief"
        $0.kind = .folder
        $0.chief = true
        $0.organizationID = owner.organizationID
        $0.createdMs = 1
    }
    let empty = BNProject.with {
        $0.projectID = BastionID.make()
        $0.name = "Empty"
        $0.organizationID = owner.organizationID
        $0.kind = .git
        $0.createdMs = 2
    }
    let space = BNWorkspace.with {
        $0.projectID = project.projectID
        $0.workspaceID = BastionID.make()
        $0.title = "Chief"
        $0.createdMs = 3
        $0.state = .ready
    }
    let chats = ["Review the change", "How is the build?"].enumerated().map { index, title in
        BNChat.with {
            $0.chatID = BastionID.make()
            $0.workspaceID = space.workspaceID
            $0.title = title
            $0.agent = "claude"
            $0.nativeSessionID = "chief-\(index)"
            $0.createdMs = UInt64(index + 4)
            $0.state = index == 0 ? .requiresAction : .running
        }
    }
    return BNHostSnapshot.with {
        $0.organizations = [owner]
        $0.projects = [project, empty]
        $0.workspaces = [space]
        $0.chief = .with { $0.projectID = project.projectID; $0.workspaceID = space.workspaceID }
        $0.chats = chats
    }
}

@MainActor private func a3910Board(_ test: @MainActor (AppModel, DashboardController, AgentsLink) async throws -> Void) async throws {
    try await withFixApp(snapshot: a3910Snapshot()) { app, dock in
        try await a35Until("the two threads") { app.hosts["rec-box"]?.work.chiefThreads.count == 2 }
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .agents)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let link = AgentsLink.of(model)
        try await a35Until("the dashboard reader") { link.chat === app.chat && link.arming.onScreen }
        try await test(app, board, link)
    }
}

@MainActor @Test func a3910_chiefAcrossProjectsKeepsCountsAndOpensTheExactExistingThread() async throws {
    try await a3910Board { app, board, link in
        let model = board.model
        let all = model.state
        #expect(all.all.count == 2 && all.running.count == 1 && all.waiting.count == 1)
        #expect(AgentsChief.ordinary(all).leads.isEmpty)
        #expect(link.front(in: all) == nil)
        #expect(model.agentTargets.isEmpty)
        let machine = try #require(model.chief.machines.first)
        #expect(machine.name == "Box" && machine.threads.count == 2)
        #expect(model.chief.status == .needsYou)
        let thread = try #require(machine.threads.first(where: { $0.title == "Review the change" }))
        let project = try #require(all.emptyProjects.first)
        link.focus(project.id)
        #expect(link.visible(in: all).all.isEmpty)
        link.selectChief()
        #expect(link.showsChief && link.projectID == project.id && model.state == all)
        let owner = try #require(model.owner)
        owner.chief.send = { _, _, _ in Issue.record("Opening a known thread must not create one") }
        let visit = try #require(AgentsChief.Visit(model, link: link))
        visit.open(thread, on: machine, in: model)
        let shown = thread.target.shown
        #expect(owner.chief.phase == .shown(hostID: shown.hostID, workspaceID: shown.workspaceID))
        #expect(app.chat.shown == shown)
        #expect(owner.dashboard === board)
    }
}

@MainActor @Test func a3910_staleSessionBirthHostConnectionPresentationAndCoveredControlsCannotOpen() async throws {
    try await a3910Board { app, board, link in
        let model = board.model
        let owner = try #require(model.owner)
        let machine = try #require(model.chief.machines.first)
        let thread = try #require(machine.threads.first)
        link.selectChief()
        let visit = try #require(AgentsChief.Visit(model, link: link))
        let original = try #require(app.hosts[machine.id])
        let index = try #require(original.work.chats.firstIndex(where: { $0.chatID == thread.id }))
        @MainActor func reject() {
            visit.open(thread, on: machine, in: model)
            #expect(!owner.chief.isOn)
            #expect(app.work.chiefWorkspace == nil)
            app.hosts[machine.id] = original
        }
        app.hosts[machine.id]?.work.chats[index].nativeSessionID = "another"
        reject()
        app.hosts[machine.id]?.work.chats[index].createdMs += 1
        reject()
        app.hosts[machine.id]?.work.workspaces[0].createdMs += 1
        reject()
        app.hosts[machine.id]?.work.chats.append(original.work.chats[index])
        reject()
        app.hosts[machine.id]?.work.projects.append(original.work.projects[0])
        reject()
        app.hosts[machine.id]?.welcomeHostID = "different"
        reject()
        app.hosts[machine.id]?.connectionState = .disconnected
        #expect(AgentsChief.read(model.state, in: model).machines.isEmpty)
        reject()
        let cover = NSView(frame: owner.root.bounds)
        owner.root.addSubview(cover)
        reject()
        cover.removeFromSuperview()
        board.openWindow()
        try #require(board.isDetached)
        reject()
        board.returnToDock()
        owner.root.layoutSubtreeIfNeeded()
        reject()
    }
}

@MainActor @Test func a3910_narrowEmptyProjectStillShowsAnAccessibleChiefAndNoInventedStatus() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }

    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    model.registeredApp = { nil }
    model.page = .agents
    let project = AgentsProject(id: .init(hostID: "one", projectID: "studio"), name: "Studio", machine: "Mac")
    let other = DashboardAgent(id: "other", hostID: "one", workspaceID: "unknown", name: "Chat",
                               model: "Agent", task: "A projectless chat", status: .idle)
    model.read = { DashboardState(leads: [other], emptyProjects: [project]) }
    model.refresh()
    let link = AgentsLink.of(model)
    link.focus(project.id)
    let view = NSHostingView(rootView: DashboardAgentsPage(model: model))
    let size = NSSize(width: 336, height: 640)
    let window = host(view, size: size)
    defer { window.close() }

    @MainActor func node(_ id: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a35Until("Chief and the project explanation") {
        node("dashboard.agents.chief") != nil && node("dashboard.agents.empty.all") != nil
    }
    try #require(node("dashboard.agents.chief")?.accessibilityPerformPress?() == true)
    try await a35Until("the Chief selection") { link.showsChief && node("dashboard.agents.chief.detail") != nil }
    #expect(model.chief.status == nil && link.projectID == project.id)
    Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3910-chief-narrow.png")
    link.focus(nil)
    #expect(AgentsChief.ordinary(model.state).leads == [other])
    #expect(link.pin(other, in: model.state))
    #expect(!link.showsChief && link.front(in: model.state) == other)
}
