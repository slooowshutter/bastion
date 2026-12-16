import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4500Picker(
    _ check: @MainActor (A1712Bench, SidebarView, AgentsLink, AgentsProject.ID, AgentsProject.ID, AgentsProject.ID) throws -> Void
) async throws {
    try await a2206Layout(.notion) {
        let bench = try A1712Bench(A959States())
        let model = bench.model, hosts = bench.hosts
        hosts.hosts[0].work.projects.append(.with { $0.projectID = "empty"; $0.name = "App" })
        bench.window.work.hosts = { hosts.hosts }
        bench.window.chat.hosts = { hosts.hosts }
        bench.window.refresh()
        bench.window.dock.showWorkspaces()
        bench.window.dock.controller.home.show(page: .agents)
        bench.window.root.layoutSubtreeIfNeeded()
        model.refresh()
        model.followNeedsYouProject(bench.work)
        model.openChat = { _ in Issue.record("Filtering opened a chat") }
        model.needsYou.send = { _, _, done in Issue.record("Filtering sent an answer"); done(nil) }
        let sidebar = try #require(model.needsYou.sidebar())
        let link = AgentsLink.of(model)
        try await bench.until("Agents has a visible project picker") {
            link.pinned != nil && link.arming.onScreen && link.accessCover?.covered == false
        }
        model.noteNeedsYouWindow(visible: true)
        let home = AgentsProject.ID(hostID: hosts.hosts[0].chip.id, projectID: "p-app")
        let remote = AgentsProject.ID(hostID: hosts.hosts[1].chip.id, projectID: "p-app")
        let empty = AgentsProject.ID(hostID: home.hostID, projectID: "empty")
        try #require(sidebar.hostID == home.hostID)
        let choices = AgentsProject.choices(in: model.state)
        try #require(Set(choices.map(\.id)) == Set([home, remote, empty]))
        let workspace = sidebar.selectedWorkspaceID
        try check(bench, sidebar, link, home, remote, empty)
        #expect(sidebar.hostID == home.hostID && sidebar.selectedWorkspaceID == workspace)
        #expect(bench.spy.workspaces.isEmpty && bench.spy.updates.isEmpty)
    }
}

@MainActor @Test func a4500_explicitLocalAndAllChoicesFollowTheSidebarAndRemoteStaysLocal() async throws {
    try await a4500Picker { bench, sidebar, link, home, remote, empty in
        let model = bench.model
        let choices = AgentsProject.choices(in: model.state)
        let before = link.projectVisit
        let keyboard = AgentsTreeKeys(try #require(model.state.leads.first), in: model, link: link)
        link.projectPicker(choices)(home)
        try #require(link.projectID == home && sidebar.agentProject == home && model.needsYou.projectID == home)
        #expect(link.projectVisit != before && !link.arming.isArmed)
        #expect(!keyboard.press(visible: true) { _ in Issue.record("Old card accepted a key") })
        link.projectPicker(choices)(remote)
        #expect(link.projectID == remote && sidebar.agentProject == home && model.needsYou.projectID == home)
        link.projectPicker(choices)(home)
        #expect(link.projectID == home)
        link.projectPicker(choices)(empty)
        #expect(link.projectID == empty && sidebar.agentProject == empty && model.needsYou.projectID == empty)
        #expect(link.visible(in: model.state).emptyProjects.map(\.id) == [empty])
        link.focus(remote)
        #expect(sidebar.agentProject == empty)
        link.projectPicker(choices)(nil)
        #expect(link.projectID == nil && sidebar.projectID == nil && model.needsYou.projectID == nil)
        #expect(link.visible(in: model.state) == model.state && !link.arming.isArmed)
    }
}

@MainActor @Test func a4500_menuExpiresAcrossReplacementsAmbiguityAndReturningToThePage() async throws {
    try await a4500Picker { bench, sidebar, link, home, remote, empty in
        let hosts = bench.hosts, model = bench.model
        let choices = AgentsProject.choices(in: model.state)
        let select = link.projectPicker(choices)
        let first = hosts.hosts[0].work.projects[0]
        hosts.hosts[0].work.projects[0].createdMs += 1
        select(home)
        #expect(link.projectID == nil && sidebar.projectID == nil)
        hosts.hosts[0].work.projects[0] = first
        hosts.hosts[0].work.projects.append(first)
        select(home)
        #expect(link.projectID == nil && sidebar.projectID == nil)
        hosts.hosts[0].work.projects.removeLast()
        let other = hosts.hosts[1]
        hosts.hosts.append(other)
        select(remote)
        #expect(link.projectID == nil)
        hosts.hosts.removeLast()
        select(home)
        try #require(link.projectID == home && sidebar.agentProject == home)
        let stale = link.projectPicker(choices)
        link.focus(remote)
        link.focus(home)
        stale(nil)
        #expect(link.projectID == home && sidebar.agentProject == home)
        let transferred = link.projectPicker(choices)
        link.presentationChanged()
        transferred(empty)
        #expect(link.projectID == home && sidebar.agentProject == home)
        let left = link.projectPicker(choices)
        model.page = .needsYou
        left(empty)
        model.page = .agents
        left(remote)
        #expect(link.projectID == home && sidebar.agentProject == home)
    }
}

@MainActor @Test func a4500_switchingAwayAndBackRetiresTheApprovalWithoutAnotherRead() async throws {
    try await a3725Scene { scene in
        let link = scene.link, model = scene.model
        let agent = try scene.agent
        let choices = AgentsProject.choices(in: model.state)
        let other = try #require(choices.first { $0.id.hostID != scene.hostID })
        let approval = try scene.current()
        let button = try #require(approval.buttons.first { $0.allows })
        let generation = try #require(await scene.wire.connection.chatActionGeneration)
        try await a923Until("Agents approval armed") { link.isArmed(approval, of: agent) }
        let watched = await scene.wire.host.subscribed
        model.noteNeedsYouWindow(visible: true)
        link.projectPicker(choices)(other.id)
        try #require(link.projectID == other.id)
        link.projectPicker(choices)(nil)
        try #require(link.projectID == nil)
        #expect(!link.isArmed(approval, of: agent))
        #expect(!link.answer(button, request: approval, of: agent, generation: generation))
        #expect(await scene.wire.host.commands.isEmpty)
        #expect(await scene.wire.host.subscribed == watched)
    }
}
