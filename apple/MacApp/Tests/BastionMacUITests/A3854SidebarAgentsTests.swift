import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3854_switchedMacMarkEmptyProjectAndLocalChoicesOnAndOffTheAgentsPage() async throws {
    try await a2206Layout(.notion) {
        let bench = try A1712Bench(A959States())
        let model = bench.model, hosts = bench.hosts
        let color = try #require(ProjectFace.colors.first)
        let image = try #require(ProjectSymbol(name: "heart", color: color).image())
        hosts.hosts[0].work.projects[0].icon.image = image
        hosts.hosts[0].work.projects.append(.with { $0.projectID = "empty"; $0.name = "Empty" })
        bench.window.work.hosts = { hosts.hosts }
        bench.window.chat.hosts = { hosts.hosts }
        bench.window.refresh()
        bench.window.dock.showWorkspaces()
        bench.window.dock.controller.home.show(page: .needsYou)
        bench.window.root.layoutSubtreeIfNeeded()
        model.refresh()
        model.followNeedsYouProject(bench.work)
        let sidebar = try #require(model.needsYou.sidebar())
        try #require(!sidebar.isHiddenOrHasHiddenAncestor && sidebar.window != nil)
        let home = AgentsProject.ID(hostID: hosts.hosts[0].chip.id, projectID: "p-app")
        let remote = AgentsProject.ID(hostID: hosts.hosts[1].chip.id, projectID: "p-app")
        let empty = AgentsProject.ID(hostID: home.hostID, projectID: "empty")
        let selected = sidebar.selectedWorkspaceID
        let total = model.state.all.count, count = model.needsYouPageCount
        try #require(sidebar.hostID == home.hostID)
        let choices = AgentsProject.choices(in: model.state)
        try #require(Set(choices.map(\.id)) == Set([home, remote, empty]))
        try #require(choices.first(where: { $0.id == home })?.name == choices.first(where: { $0.id == remote })?.name)
        let menu = sidebar.projectMenu()
        let app = try #require(menu.items.firstIndex { $0.title.hasPrefix("App ") })
        let idle = try #require(menu.items.firstIndex { $0.title.hasPrefix("Empty ") })

        menu.performActionForItem(at: app)
        let link = AgentsLink.of(model)
        try #require(sidebar.projectID == home.projectID)
        try #require(link.projectID == home)
        sidebar.layoutSubtreeIfNeeded()
        try #require(sidebar.footer.mark.image != nil)
        model.page = .agents
        try await bench.until("Agents shows the Sidebar's first choice") { link.pinned != nil }
        #expect(link.projectID == home)
        #expect(sidebar.footer.face == .image(image))
        #expect(!sidebar.footer.mark.isHidden && sidebar.footer.bounds.contains(sidebar.footer.mark.frame))
        #expect(model.needsYou.projectID == home)
        #expect(link.visible(in: model.state).all.allSatisfy { $0.project?.id == home })
        #expect(link.front(in: link.visible(in: model.state))?.hostID == home.hostID)
        Attachment.record(try Snapshotter.png(of: sidebar, size: sidebar.bounds.size, scale: 1), named: "a3854-mark.png")

        link.focus(remote)
        try await bench.until("The other Mac's agent can be pinned locally") { link.pinned == "c-fail" }
        model.page = .needsYou
        bench.window.root.layoutSubtreeIfNeeded()
        model.refresh()
        model.page = .agents
        try await bench.until("Local choice survives another page") { link.projectID == remote && link.pinned == "c-fail" }
        #expect(sidebar.projectID == home.projectID && model.needsYou.projectID == home)
        model.page = .needsYou
        bench.window.root.layoutSubtreeIfNeeded()
        sidebar.projectMenu().performActionForItem(at: app)
        #expect(link.projectID == home && model.needsYou.projectID == home)
        sidebar.projectMenu().performActionForItem(at: idle)
        #expect(link.projectID == empty && model.needsYou.projectID == empty)
        model.page = .agents
        try await bench.until("An empty project shows no previously pinned agent") { link.pinned == nil }
        #expect(link.visible(in: model.state).emptyProjects.map(\.id) == [empty])
        #expect(model.state.all.count == total && model.needsYouPageCount == count)
        #expect(sidebar.selectedWorkspaceID == selected)
        sidebar.projectMenu().performActionForItem(at: 0)
        sidebar.layoutSubtreeIfNeeded()
        try await bench.until("All projects restores all agents") {
            link.projectID == nil && link.pinned != nil && sidebar.footer.mark.isHidden
        }
        #expect(link.visible(in: model.state) == model.state && model.needsYou.projectID == nil)
        link.focus(remote)
        sidebar.projectMenu().performActionForItem(at: 0)
        #expect(link.projectID == nil)
        #expect(bench.spy.workspaces.isEmpty && bench.spy.updates.isEmpty)
    }
}

@MainActor @Test func a3854_onlyTheCurrentSidebarAndUnambiguousTargetsCanChangeAnAgentsFilter() throws {
    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    let sidebar = SidebarView()
    sidebar.hostID = "home"
    let record = ProjectSection(id: "a", name: "App", isGit: true, rows: [])
    let another = ProjectSection(id: "b", name: "App", isGit: true, rows: [])
    sidebar.sections = [.init(id: "one", name: "Work", projects: [record, another])]
    model.needsYou.sidebar = { sidebar }
    let menu = sidebar.projectMenu()
    #expect(menu.items[2].title != menu.items[3].title)
    menu.performActionForItem(at: 2)
    let link = AgentsLink.of(model)
    let home = AgentsProject.ID(hostID: "home", projectID: "a")
    #expect(link.projectID == home)
    let local = AgentsProject.ID(hostID: "other", projectID: "a")
    link.focus(local)
    sidebar.sections = [.init(id: "one", name: "Work", projects: [record, record])]
    menu.performActionForItem(at: 2)
    #expect(sidebar.projectID == nil && link.projectID == local)
    sidebar.hostID = "changed"
    menu.performActionForItem(at: 0)
    #expect(link.projectID == local)
    model.needsYou.sidebar = { nil }
    sidebar.projectMenu().performActionForItem(at: 0)
    #expect(link.projectID == local)
}

@MainActor @Test func a3854_leavingAndReturningBeforeDispatchInvalidatesStopAndApproval() async throws {
    try await withA35 { bench in
        let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
        let sidebar = SidebarView()
        let chip = HostChip(id: Fixture.workHostID, name: "Mac", shortName: "Mac", colorHex: "")
        var host = WorkHost(chip: chip, work: WorkState())
        host.work.projects = [.with { $0.projectID = "p-app"; $0.name = "App" }]
        host.work.workspaces = [a959Workspace("one", "Build")]
        host.work.chats = [a959Chat("lead", "one", state: .running, minutesAgo: 1)]
        host.work.chats[0].lastSeq = 10
        let agent = DashboardAgent(id: "lead", hostID: chip.id, workspaceID: "one",
                                   project: AgentsProject.ordered([host]).first, name: "Build",
                                   model: "Agent", task: "Build", status: .running)
        sidebar.hostID = chip.id
        sidebar.sections = WorkspaceList.sections(host.work)
        model.needsYou.sidebar = { sidebar }
        model.read = { DashboardState(leads: [agent]) }
        model.page = .agents
        model.refresh()
        let link = AgentsLink.of(model)
        link.chat = bench.chat
        bench.chat.hosts = { [host] in [host] }
        bench.chat.sampleState = { _ in nil }
        let connection = bench.connection
        bench.chat.connection = { _ in connection }
        bench.chat.isReady = { _ in true }
        let generation = try #require(await bench.connection.chatActionGeneration)
        link.appeared()
        let action = try #require(link.action(for: agent))
        try #require(link.perform(action, generation: generation, in: model))
        @MainActor func roundTrip() {
            sidebar.projectMenu().performActionForItem(at: 2)
            #expect(link.projectID == agent.project?.id)
            sidebar.projectMenu().performActionForItem(at: 0)
            #expect(link.projectID == nil)
        }
        roundTrip()
        try await a35Until("the queued Stop was refused") { link.call(for: action)?.recheck != nil }
        #expect(!link.perform(action, generation: generation, in: model))
        let sample = a959Asking(host.work.chats[0], said: "Check changes", [a959Request("ask")])
        bench.chat.sampleState = { _ in sample }
        link.clock = { 0 }
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        link.saw(rect, in: rect)
        let request = try #require(link.detail(of: agent, timeZone: .gmt, locale: .current).request)
        let button = try #require(request.buttons.first)
        let delay = link.armDelay
        link.clock = { delay }
        try #require(link.answer(button, request: request, of: agent))
        roundTrip()
        #expect(!link.isArmed(request, of: agent))
        try await a35Until("the queued reply was refused") { !link.isSending(request.requestID, of: agent) }
        let sent: [String] = await bench.commands { body in
            switch body {
            case .answerApproval: "approval"
            case .checkedChatAction: "stop"
            default: nil
            }
        }
        #expect(sent.isEmpty)
        #expect(link.failure(of: request.requestID, of: agent)?.contains("project selection changed") == true)
    }
}
