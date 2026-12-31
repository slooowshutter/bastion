import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func fixclick_workspaceSelectionKeepsBothListsMounted() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
        let sidebar = panel.sidebar
        let first = Fixture.chatWorkspaceID
        let next = "ws-ide-rebuild"
        let old = try #require(sidebar.block("r:" + first))
        let new = try #require(sidebar.block("r:" + next))
        let classic = try #require(find(panel.list, WorkID.row(next)))
        let name = try #require(find(classic, WorkID.rowName(next)) as? NSTextField)
        #expect(old.isAccessibilitySelected() && !new.isAccessibilitySelected())

        new.performClick(nil)
        scene.root.layoutSubtreeIfNeeded()
        #expect(sidebar.selectedWorkspaceID == next && panel.list.selectedWorkspaceID == next)
        #expect(sidebar.block("r:" + first) === old && sidebar.block("r:" + next) === new)
        #expect(!old.isAccessibilitySelected() && new.isAccessibilitySelected())
        #expect(find(panel.list, WorkID.row(next)) === classic)
        #expect(classic.isAccessibilitySelected())
        #expect(name.font == Theme.Font.ui(Theme.List.nameSize, .medium))

        AppearanceSettings.current.layout = .classic
        scene.root.layoutSubtreeIfNeeded()
        #expect(press(panel.list, WorkID.row(first)))
        scene.root.layoutSubtreeIfNeeded()
        #expect(panel.list.selectedWorkspaceID == first)
        #expect(find(panel.list, WorkID.row(next)) === classic)
        #expect(!classic.isAccessibilitySelected())
        #expect(name.font == Theme.Font.ui(Theme.List.nameSize, .regular))
    }
}

@MainActor @Test func fixclick_expandedChatsFollowSelectionThroughHomeAndChief() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 600), styleMask: .titled, backing: .buffered, defer: false)
    let sidebar = SidebarView()
    window.contentView = sidebar
    sidebar.hostID = "host"
    sidebar.byOwner = true
    sidebar.archive = { _ in { Issue.record("Selecting a row must not archive it") } }
    let row = WorkspaceRow(id: "w", name: "Guide", branch: "main", status: .ready, detail: "", portBase: 0)
    sidebar.sections = [OrganizationSection(id: "o", name: "Studio", projects: [
        ProjectSection(id: "p", name: "Guide", isGit: true, rows: [row])
    ])]
    sidebar.selectedWorkspaceID = "w"
    sidebar.chats = ["w": [.init(id: "a", title: "First", dot: .idle), .init(id: "b", title: "Second", dot: .working)]]
    sidebar.shownChatID = "a"
    sidebar.layoutSubtreeIfNeeded()
    #expect(press(sidebar, SidebarID.conversations("w")))
    sidebar.layoutSubtreeIfNeeded()
    let a = try #require(sidebar.block("c:w/a"))
    let b = try #require(sidebar.block("c:w/b"))
    let archive = try #require(find(sidebar, SidebarID.rowArchive("w")))
    #expect(!archive.isHidden)
    #expect(a.isAccessibilitySelected() && !b.isAccessibilitySelected())
    sidebar.shownChatID = "b"
    sidebar.layoutSubtreeIfNeeded()
    #expect(!a.isAccessibilitySelected() && b.isAccessibilitySelected())
    for (event, key) in [(ChiefEvents.didChange, ChiefEvents.onKey), (HomeEvents.didChange, HomeEvents.onKey)] {
        for on in [true, false] {
            NotificationCenter.default.post(name: event, object: window, userInfo: [key: on])
            sidebar.layoutSubtreeIfNeeded()
            #expect(sidebar.block("c:w/b") === b)
            #expect(b.isAccessibilitySelected() == !on)
        }
    }
    sidebar.selectedWorkspaceID = nil
    sidebar.layoutSubtreeIfNeeded()
    #expect(archive.isHidden && !b.isAccessibilitySelected())
    sidebar.hostID = "other"
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.block("c:w/b") == nil)
}

@MainActor @Test func fixclick_leavingANewWorkspaceRestoresTheSavedFold() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "graphite")
        defer { scene.finish() }
        let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
        let sidebar = panel.sidebar
        let next = "ws-ide-rebuild"
        let group = SidebarGroup.of(sidebar.progress[next]?.stage)
        if !SidebarFolds.current.isFolded(group) { SidebarFolds.current.toggle(group) }
        sidebar.showCreated(next)
        sidebar.selectedWorkspaceID = next
        sidebar.layoutSubtreeIfNeeded()
        #expect(sidebar.block("r:" + next) != nil)
        sidebar.selectedWorkspaceID = Fixture.chatWorkspaceID
        sidebar.layoutSubtreeIfNeeded()
        #expect(sidebar.block("r:" + next) == nil)
        #expect(SidebarFolds.current.isFolded(group))
    }
}

@MainActor @Test func fixclick_workspaceSwitchKeepsMatchingPickersButRetiresChatActions() async throws {
    try await a2206Layout(.notion) {
        let project = BastionID.make(), org = BastionID.make()
        let first = BastionID.make(), second = BastionID.make()
        var snapshot = BNHostSnapshot()
        snapshot.organizations = [makeOrganization(org, "Studio")]
        snapshot.projects = [.with { $0.projectID = project; $0.organizationID = org; $0.name = "Guide"; $0.kind = .git },
                             ChiefSamples.project(organizationID: org)]
        snapshot.workspaces = [first, second].map { id in
            .with { $0.workspaceID = id; $0.projectID = project; $0.name = id; $0.state = .ready }
        } + [ChiefSamples.workspace()]
        snapshot.chats = [first, second].map { id in
            .with { $0.chatID = BastionID.make(); $0.workspaceID = id; $0.agent = "claude"; $0.state = .idle }
        } + ChiefSamples.threads()
        snapshot.chief = ChiefSamples.home
        snapshot.agents = AgentSamples.agents
        try await withFixApp(snapshot: snapshot) { app, dock in
            app.work.show(workspaceID: first, onHost: "rec-box")
            dock.controller.home.leave()
            dock.rootView.layoutSubtreeIfNeeded()
            let sidebar = try #require(dock.workShell.view.list as? WorkPanelView).sidebar
            let hosts = app.chat.hosts
            var reads = 0
            app.chat.hosts = { reads += 1; return hosts() }
            let dots = app.chat.railDots()
            app.chat.hosts = hosts
            #expect(reads == 1)
            #expect(Set(dots.map(\.id)) == Set(snapshot.chats.map(\.chatID)))
            let pane = try #require(app.chat.frontSlot?.pane)
            let firstChat = try #require(app.chat.shown?.chatID)
            #expect(dock.controller.dock.panel(DockChatHost.panelID(firstChat))?.view === pane.superview)
            #expect(find(app.chat.header, ChatTabsID.tab(firstChat)) == nil)
            let picker = try #require(find(pane, ComposerID.model))
            let attach = try #require(find(pane, ComposerID.attach) as? NSButton)
            let send = try #require(find(pane, ComposerID.send) as? NSButton)
            let list = pane.list
            #expect(press(sidebar, SidebarID.row(second)))
            dock.rootView.layoutSubtreeIfNeeded()
            #expect(app.chat.shown?.workspaceID == second)
            #expect(app.chat.frontSlot?.pane === pane && pane.list !== list)
            #expect(find(pane, ComposerID.model) === picker)
            #expect(attach.action == nil && send.action == nil)
            #expect(find(pane, ComposerID.attach) !== attach && find(pane, ComposerID.send) !== send)

            #expect(press(sidebar, ChiefID.row))
            #expect(dock.controller.chief.isOn)
            var visited: [String] = []
            let draw = app.work.changed
            app.work.changed = { [weak app] in
                if let id = app?.work.selected?.workspace.workspaceID { visited.append(id) }
                draw()
            }
            defer { app.work.changed = draw }
            #expect(press(sidebar, SidebarID.row(first)))
            dock.rootView.layoutSubtreeIfNeeded()
            #expect(!dock.controller.chief.isOn && app.chat.shown?.workspaceID == first)
            #expect(!visited.contains(second))
        }
    }
}
