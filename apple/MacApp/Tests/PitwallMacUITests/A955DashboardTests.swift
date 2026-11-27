import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A955: the Dashboard's tab of the dock. The "+" of a group, the
// command bar and the menu open the one tab, on the page asked, and its page is
// kept. Overview reads the app's chats from scripted hosts (two machines, a lead
// with a sub-agent, one that waits, one that runs, one that finished, one that
// failed, a workspace that moved and one archived) and shows nothing the app
// does not know; a row that waits opens its chat. Every other page says "This
// page is being built" with the web's words. Never on the screen.

/// The moment of the scripted hosts: 2:23 PM, 12 November 2026, UTC.
private let a955Now = Date(timeIntervalSince1970: 1_794_493_380)
private let a955NowMs: UInt64 = 1_794_493_380_000

private func a955Chat(_ id: String, _ workspace: String, _ title: String, state: PWSessionState = .idle, minutesAgo: UInt64, parent: String = "") -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.agent = "claude"
    chat.title = title
    chat.model = "opus"
    chat.state = state
    chat.createdMs = a955NowMs - 3_600_000
    chat.activeMs = a955NowMs - minutesAgo * 60_000
    chat.parentChatID = parent
    return chat
}

private func a955Workspace(_ id: String, _ name: String, state: PWWorkspaceState = .ready, created: UInt64) -> PWWorkspace {
    var workspace = PWWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p-app"
    workspace.name = name
    workspace.branch = "bern/\(id)"
    workspace.state = state
    workspace.createdMs = created
    return workspace
}

/// Two machines: on the first, "Alpha" (a lead that waits for an approval, and its running sub-agent), "Beta"
/// (one that runs, one that finished unseen), "Gone" (moved away) and "Old" (archived); on the second, "Gamma"
/// (one whose last turn failed).
@MainActor
private func a955Hosts(_ chips: [HostChip]) -> [WorkHost] {
    var home = WorkState()
    var project = PWProject()
    project.projectID = "p-app"
    project.name = "app"
    project.kind = .git
    home.projects = [project]
    home.workspaces = [
        a955Workspace("w-alpha", "Alpha", created: 4), a955Workspace("w-beta", "Beta", created: 3),
        a955Workspace("w-gone", "Gone", state: .moved, created: 2), a955Workspace("w-old", "Old", state: .archived, created: 1),
    ]
    var ask = a955Chat("c-ask", "w-alpha", "Fix the login", state: .requiresAction, minutesAgo: 2)
    ask.pendingApprovals = 1
    var sub = a955Chat("c-sub", "w-alpha", "Check the tests", state: .running, minutesAgo: 1, parent: "c-ask")
    sub.model = "sonnet"
    var done = a955Chat("c-done", "w-beta", "Rename the badge", minutesAgo: 30)
    done.lastSeq = 5
    home.chats = [
        ask, sub, a955Chat("c-run", "w-beta", "Write the docs", state: .running, minutesAgo: 1), done,
        a955Chat("c-moved", "w-gone", "Moved chat", minutesAgo: 9), a955Chat("c-arch", "w-old", "Archived chat", minutesAgo: 9),
    ]
    var other = WorkState()
    other.projects = [project]
    other.workspaces = [a955Workspace("w-gamma", "Gamma", created: 5)]
    other.chats = [a955Chat("c-fail", "w-gamma", "Deploy", minutesAgo: 40)]
    return [WorkHost(chip: chips[0], work: home), WorkHost(chip: chips[1], work: other)]
}

/// The state of "Deploy": its last turn failed.
private func a955Failed() -> ChatState {
    var state = ChatState()
    state.chat = a955Chat("c-fail", "w-gamma", "Deploy", minutesAgo: 40)
    var turn = ChatTurn()
    var completed = PWTurnCompleted()
    completed.status = .failed
    turn.completed = completed
    state.entries = [ChatEntry(id: "turn-t1", turnID: "t1", tsMs: a955NowMs - 2_400_000, body: .turn(turn))]
    return state
}

/// Design 15's fixture window on the scripted hosts, its Dashboard at their moment.
@MainActor
private func a955Window() throws -> (window: FixtureDock, dashboard: DashboardController) {
    let model = try Fixture.shellModel()
    let window = FixtureDock(model: model, state: WorkState(), chats: ["c-fail": a955Failed()])
    let hosts = a955Hosts(model.hosts)
    window.work.hosts = { hosts }
    window.chat.hosts = { hosts }
    window.review.hosts = { hosts }
    // The host's Claude list names the models (the fixture's, as the engine gives it).
    window.chat.setModelList(AgentSamples.claudeModels, ofAgent: "claude", onHost: hosts[0].chip.id)
    window.refresh()
    let dashboard = try #require(window.dock.controller.dashboard)
    dashboard.model.clock = { a955Now }
    dashboard.model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    dashboard.model.refresh()
    return (window, dashboard)
}

/// The tab's view alone, drawn as the window shows it, into `/tmp/a955-shots/test-<name>.png`; the share of its
/// pixels that are not its ground. The view is SwiftUI on the tokens of its own style: no other test changes them.
@MainActor
private func a955Draw(_ dashboard: DashboardController, _ name: String) throws -> Double {
    let size = dashboard.view.bounds.size
    let png = try Snapshotter.png(of: dashboard.view, size: size)
    let folder = URL(fileURLWithPath: "/tmp/a955-shots", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appendingPathComponent("test-\(name).png"))
    return inkShare(of: png, background: dashboard.model.look.tokens.work.color())
}

/// Picks an item as a click does: the action of its target.
@MainActor
private func a955Pick(_ item: NSMenuItem) throws {
    let target = try #require(item.target)
    let action = try #require(item.action)
    #expect(item.isEnabled)
    _ = target.perform(action, with: item)
}

private let tab = DashboardController.panelID

@MainActor @Test func a955_thePlusAndTheCommandBarOpenTheOneTabOnThePageAsked() throws {
    let (window, dashboard) = try a955Window()
    let dock = window.view
    #expect(dock.panel(tab) == nil && !dock.closedPanels.contains { $0.id == tab }, "no tab until it is opened, and the \"+\" lists none")

    // The "+" of the workspaces' group: "Dashboard", after "New terminal"; picked, the tab opens in that group, in front.
    let home = try #require(dock.model.group(holding: DockWorkShell.panelID)?.id)
    let plus = try #require(dock.groupView(home)).plusMenu()
    let ids = plus.items.map(\.identifier)
    let item = try #require(plus.items.first { $0.identifier == DockPlusID.dashboard })
    #expect(item.title == "Dashboard" && item.image != nil)
    #expect(ids.firstIndex(of: DockPlusID.dashboard) == (ids.firstIndex(of: DockPlusID.newTerminal) ?? -2) + 1)
    try a955Pick(item)
    window.root.layoutSubtreeIfNeeded()
    let group = try #require(dock.model.group(holding: tab))
    #expect(group.id == home && group.active == tab)
    #expect(dock.panel(tab)?.title == "Dashboard" && dock.panel(tab)?.isWork == true)

    // The command bar: "Dashboard: Open" and one command for each page; a page asked brings the one tab forward on it.
    let commands = Dictionary(window.dock.controller.palette.commands().map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })
    let titles = ["Dashboard: Open"] + DashboardPage.all.map { "Dashboard: \($0.title)" }
    for title in titles { #expect(commands[title] != nil, "\(title)") }
    dock.change { $0.activate(DockWorkShell.panelID) }
    try #require(commands["Dashboard: Machines"]).run()
    #expect(dashboard.model.page == .machines)
    #expect(dock.model.group(holding: tab)?.id == home && dock.model.group(holding: tab)?.active == tab, "the same tab, in front")
    #expect(dock.model.panels.filter { $0 == tab }.count == 1, "one tab only")

    // The "+" of another group brings the one tab forward where it is, on the page it keeps.
    let tools = try #require(dock.model.group(holding: "changes")?.id)
    let toolsPlus = try #require(dock.groupView(tools)).plusMenu()
    try a955Pick(try #require(toolsPlus.items.first { $0.identifier == DockPlusID.dashboard }))
    #expect(dock.model.group(holding: tab)?.id == home && dashboard.model.page == .machines)

    // The menu item does the same.
    let menuItem = DashboardMenu.makeItem()
    #expect(menuItem.title == "Dashboard")

    // Closed by the person, it is forgotten: the "+" lists it in its own item, never among the closed tabs.
    dock.change { $0.close(tab) }
    #expect(dock.panel(tab) == nil && !dock.closedPanels.contains { $0.id == tab })
    #expect(try #require(dock.groupView(home)).plusMenu().items.contains { $0.identifier == DockPlusID.dashboard })
    window.dock.controller.openDashboard(page: .overview)
    #expect(dock.model.group(holding: tab) != nil && dashboard.model.page == .overview)
}

@MainActor @Test func a955_thePageInFrontIsKeptAndTheTabWithTheLayout() throws {
    // The page: in the defaults it is given (the app's own in the app bundle, memory anywhere else).
    let suite = "a955-page-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let defaults = try #require(UserDefaults(suiteName: suite))
    let style = StyleModel(defaults: defaults)
    let first = DashboardModel(style: style, defaults: defaults)
    #expect(first.page == .overview)
    first.page = .usage
    #expect(DashboardModel(style: style, defaults: defaults).page == .usage, "kept for the next launch")
    #expect(SettingsDefaults.app(arguments: ["PitwallApp", "--fixture"], bundlePath: "/Applications/Pitwall.app") is MemoryDefaults)

    // The tab: saved with the layout of the window, as the other tabs are, and back with it.
    let folder = URL(fileURLWithPath: "/tmp/pw-a955-\(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DockStore(directory: folder)
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.attachDashboard()
    scene.controller.keepLayout(in: store)
    scene.controller.openDashboard(page: .tools)
    #expect(store.load(workspace: Fixture.chatWorkspaceID)?.panels.contains(tab) == true)
    let again = try A905Scene(theme: "graphite")
    defer { again.finish() }
    again.controller.attachDashboard()
    again.controller.keepLayout(in: store)
    #expect(again.dock.model.group(holding: tab) != nil, "the saved layout shows the tab")
}

@MainActor @Test func a955_overviewReadsTheAppsChatsAndShowsNothingItDoesNotKnow() throws {
    let (window, dashboard) = try a955Window()
    let state = dashboard.model.state
    // The leads: each chat with no parent, of a workspace that is neither archived nor moved.
    #expect(Set(state.leads.map(\.id)) == ["c-ask", "c-run", "c-done", "c-fail"])
    let ask = try #require(state.leads.first { $0.id == "c-ask" })
    #expect(ask.name == "Alpha" && ask.task == "Fix the login" && ask.model == "Opus 5.5" && ask.status == .needsYou)
    #expect(ask.ask == "Asks for your approval" && ask.changedMs == a955NowMs - 120_000)
    // Its sub-agent goes under it, named by its own title.
    #expect(ask.children.map(\.id) == ["c-sub"])
    let sub = try #require(ask.children.first)
    #expect(sub.name == "Check the tests" && sub.task == "Started by Fix the login" && sub.model == "Sonnet 5.5" && sub.status == .running)
    #expect(state.leads.first { $0.id == "c-run" }?.status == .running)
    #expect(state.leads.first { $0.id == "c-done" }?.status == .done)
    let failed = try #require(state.leads.first { $0.id == "c-fail" })
    #expect(failed.status == .failed && failed.hostID == window.shown.hosts[1].id && failed.ask == "The last turn failed")

    // Mission Control's counts, the page list's and "Needs you": what waits and what failed. Card A955c: "Needs you"
    // counts as the status bar does, the ones that wait; the one that failed is "Failed".
    #expect(dashboard.model.count(.all) == 5 && dashboard.model.count(.running) == 2)
    #expect(dashboard.model.count(.needsYou) == 1 && dashboard.model.count(.failed) == 1)
    #expect(dashboard.model.waitingCount == 1)
    #expect(dashboard.model.inbox.map(\.id) == ["c-ask", "c-fail"] || dashboard.model.inbox.map(\.id) == ["c-fail", "c-ask"])
    #expect(state.needsYou.count == 2)
    // The filter narrows the leads, the curve and the list.
    dashboard.model.filter = .running
    #expect(Set(dashboard.model.shownLeads.map(\.id)) == ["c-ask", "c-run"], "a lead with a sub-agent that runs stays")
    #expect(dashboard.model.inbox.isEmpty)
    dashboard.model.filter = .all
    // "Since you looked": the chats with news, at the time each changed in the last three hours.
    #expect(Set(dashboard.model.events.map(\.id)) == ["c-ask", "c-done", "c-fail"])

    // The words of time, at the hosts' moment; nothing that the app does not know: no cost (the spend is left out,
    // and says why), no time it never had.
    #expect(dashboard.model.title == "Thursday 12 November, 2:23\u{202F}PM" || dashboard.model.title == "Thursday 12 November, 2:23 PM")
    #expect(DashboardOverviewPage.spendLeftOut.hasPrefix("Bastion does not keep what each turn costs"))
    #expect(!DashboardOverviewPage.spendLeftOut.contains("$") && !DashboardOverviewPage.lanesNote.contains("$"))
    #expect(dashboard.model.openUsage == nil, "no usage to open in a window with no app")
    var unknown = a955Hosts(window.shown.hosts)
    unknown[0].work.chats[0].activeMs = 1
    let read = DashboardState.make(hosts: unknown, dots: window.chat.railDots())
    #expect(read.leads.first { $0.id == "c-ask" }?.changedMs == nil, "a time that says nothing is not shown")

    // Drawn: the page has its blocks on its ground.
    window.dock.controller.openDashboard(page: .overview)
    window.root.layoutSubtreeIfNeeded()
    #expect(try a955Draw(dashboard, "overview") > 0.05)
}

@MainActor @Test func a955_aRowThatWaitsOpensItsChat() throws {
    let (window, dashboard) = try a955Window()
    window.dock.controller.openDashboard(page: .overview)
    let ask = try #require(dashboard.model.inbox.first { $0.id == "c-ask" })
    // What the row's click does, as the workspaces list opens a chat.
    dashboard.model.openChat(ask)
    window.root.layoutSubtreeIfNeeded()
    #expect(window.work.selected?.workspace.workspaceID == "w-alpha")
    #expect(window.chat.shown?.chatID == "c-ask")
    let chatTab = DockChatHost.panelID("c-ask")
    #expect(window.view.model.group(holding: chatTab)?.active == chatTab, "its tab in front")
    // One on the other machine opens there.
    let failed = try #require(dashboard.model.inbox.first { $0.id == "c-fail" })
    dashboard.model.openChat(failed)
    #expect(window.work.selected?.hostID == window.shown.hosts[1].id && window.chat.shown?.chatID == "c-fail")
}

@MainActor @Test func a955_eachOtherPageSaysItIsBeingBuiltWithTheWebsWords() throws {
    let web: [DashboardPageID: String] = [
        .needsYou: "Every question, approval and failure that waits for you, in one list you can answer from.",
        .machines: "Your Macs: what runs on each one, how fast it answers and how much room it has left.",
        .tools: "The tools your agents may use, the commands you always allow, and what each tool was used for.",
        .habits: "What your agents learned about the way you work, and the rules you gave them.",
        .usage: "What each Claude account has left in its windows, and where the tokens of the day went.",
        .memory: "What your agents remember about you and your projects, and where each memory came from.",
    ]
    #expect(DashboardPage.all.map(\.title) == ["Overview", "Needs you", "Agents", "Machines", "Tools", "Habits", "Usage", "Memory"])
    #expect(DashboardPage.all.map(\.id.rawValue) == ["overview", "needs-you", "agents", "machines", "tools", "habits", "usage", "memory"])
    let (window, dashboard) = try a955Window()
    // Each page its card has not built yet says so with the web's words. A built page has no such words, and
    // opens on its own view (lead-allowed: as the cards build the pages, from A959 on).
    for page in DashboardPage.all where page.isBuilt {
        #expect(page.building == nil, "\(page.title)")
        window.dock.controller.openDashboard(page: page.id)
        window.root.layoutSubtreeIfNeeded()
        #expect(dashboard.model.page == page.id)
    }
    for page in DashboardPage.all where !page.isBuilt {
        if let words = web[page.id] { #expect(page.building?.words == words, "\(page.title)") }
        window.dock.controller.openDashboard(page: page.id)
        window.root.layoutSubtreeIfNeeded()
        #expect(dashboard.model.page == page.id)
        #expect(DashboardBuildingPage.text(title: page.title, words: page.building?.words ?? "") == "\(page.title). \(page.building?.words ?? "")")
        // Drawn: the line in the middle of the tab, quiet, with "Back to Overview".
        let ink = try a955Draw(dashboard, page.id.rawValue)
        #expect(ink > 0.002 && ink < 0.2, "\(page.title): \(ink)")
    }
    #expect(DashboardBuildingPage.heading == "This page is being built")
    // The pages built so far.
    #expect(DashboardPage.overview.isBuilt)
    #expect(DashboardPage.needsYou.isBuilt)
}
