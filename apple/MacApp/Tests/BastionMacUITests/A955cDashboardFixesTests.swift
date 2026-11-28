import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A955c, what train 6's review found in the Dashboard and the
// command bar: a moved workspace's chat is kept from the host it moved to; an
// open Dashboard follows across workspaces, in the same group and place; the
// counts of "need you" agree, as the status bar counts them, and "Since you
// looked" says what its curve leaves; two leads of one workspace are named by
// their chats; the wait shows only when its start is known; the tab reads the
// app only while in front; the bar makes the pages' rows once per opening,
// matches a row's title and words as one text, and tells machines with the
// same name apart. Never on the screen.

private let a955cNow = Date(timeIntervalSince1970: 1_794_493_380)
private let a955cNowMs: UInt64 = 1_794_493_380_000

private func a955cChat(_ id: String, _ workspace: String, _ title: String, state: BNSessionState = .idle, minutesAgo: UInt64) -> BNChat {
    var chat = BNChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.agent = "claude"
    chat.title = title
    chat.model = "opus"
    chat.state = state
    chat.createdMs = a955cNowMs - 3_600_000
    chat.activeMs = a955cNowMs - minutesAgo * 60_000
    return chat
}

private func a955cWorkspace(_ id: String, _ name: String, state: BNWorkspaceState = .ready) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p-app"
    workspace.name = name
    workspace.branch = "bern/\(id)"
    workspace.state = state
    workspace.createdMs = 1
    return workspace
}

/// Two machines. On the first: "Alpha" (two leads: one asks, one runs), "Moved" (moved to the second machine), "Old"
/// (no time known, it finished). On the second: "Moved" again, where its chat lives now and runs; "Gamma" (failed).
@MainActor
private func a955cHosts(_ chips: [HostChip]) -> [WorkHost] {
    var project = BNProject()
    project.projectID = "p-app"
    project.name = "app"
    project.kind = .git
    var home = WorkState()
    home.projects = [project]
    var moved = a955cWorkspace("w-moved", "Moved", state: .moved)
    moved.movedToHostID = "host-id-work"
    home.workspaces = [a955cWorkspace("w-alpha", "Alpha"), moved, a955cWorkspace("w-old", "Old")]
    var ask = a955cChat("c-ask", "w-alpha", "Fix the login", state: .requiresAction, minutesAgo: 2)
    ask.pendingApprovals = 1
    var old = a955cChat("c-old", "w-old", "An old chat", minutesAgo: 0)
    old.activeMs = 1
    old.lastSeq = 4
    home.chats = [ask, a955cChat("c-run", "w-alpha", "Write the docs", state: .running, minutesAgo: 1), a955cChat("c-m", "w-moved", "Move me", minutesAgo: 30), old]
    var work = WorkState()
    work.projects = [project]
    work.workspaces = [a955cWorkspace("w-moved", "Moved"), a955cWorkspace("w-gamma", "Gamma")]
    work.chats = [a955cChat("c-m", "w-moved", "Move me", state: .running, minutesAgo: 1), a955cChat("c-fail", "w-gamma", "Deploy", minutesAgo: 40)]
    return [WorkHost(chip: chips[0], work: home), WorkHost(chip: chips[1], work: work)]
}

/// "Deploy" failed; "Fix the login" holds its approval, asked a minute and a half ago.
private func a955cStates() -> [String: ChatState] {
    var failed = ChatState()
    failed.chat = a955cChat("c-fail", "w-gamma", "Deploy", minutesAgo: 40)
    var turn = ChatTurn()
    var completed = BNTurnCompleted()
    completed.status = .failed
    turn.completed = completed
    failed.entries = [ChatEntry(id: "turn-t1", turnID: "t1", tsMs: a955cNowMs - 2_400_000, body: .turn(turn))]
    var asking = ChatState()
    var ask = a955cChat("c-ask", "w-alpha", "Fix the login", state: .requiresAction, minutesAgo: 2)
    ask.pendingApprovals = 1
    asking.chat = ask
    var tool = BNItem()
    tool.itemID = "tool-1"
    tool.kind = .toolCall
    asking.entries = [ChatEntry(id: "tool-1", turnID: "t1", tsMs: a955cNowMs - 90_000, body: .item(tool))]
    var request = BNApprovalRequested()
    request.requestID = "req-1"
    request.toolName = "Bash"
    request.inputJson = #"{"command":"swift test"}"#
    asking.approvals = [ChatApproval(itemID: "tool-1", request: request)]
    return ["c-fail": failed, "c-ask": asking]
}

/// Design 15's fixture window on the scripted hosts, never shown, its Dashboard at their moment.
@MainActor
private func a955cWindow() throws -> (window: FixtureDock, dashboard: DashboardController) {
    let model = try Fixture.shellModel()
    let window = FixtureDock(model: model, state: WorkState(), chats: a955cStates())
    let hosts = a955cHosts(model.hosts)
    window.work.hosts = { hosts }
    window.chat.hosts = { hosts }
    window.review.hosts = { hosts }
    window.refresh()
    let dashboard = try #require(window.dock.controller.dashboard)
    dashboard.model.clock = { a955cNow }
    dashboard.model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    dashboard.model.refresh()
    return (window, dashboard)
}

// MARK: - A moved workspace

@MainActor @Test func a955c_aMovedWorkspacesChatIsKeptFromTheHostItMovedTo() throws {
    let (window, dashboard) = try a955cWindow()
    let state = dashboard.model.state
    // Both machines list "Move me": the copy kept is the target's, live, with its own dot.
    let moved = try #require(state.all.first { $0.id == "c-m" })
    #expect(moved.hostID == window.shown.hosts[1].id)
    #expect(moved.status == .running)
    #expect(state.all.filter { $0.id == "c-m" }.count == 1)
    // With the moved copy alone (the target does not list it yet), it is left out, as before.
    var hosts = a955cHosts(window.shown.hosts)
    hosts[1].work.chats.removeAll { $0.chatID == "c-m" }
    let fixed = hosts
    window.chat.hosts = { fixed }
    #expect(!DashboardState.make(hosts: fixed, dots: window.chat.railDots()).all.contains { $0.id == "c-m" })
}

// MARK: - The tab across workspaces

@MainActor @Test func a955c_anOpenDashboardFollowsAcrossWorkspacesInTheSameGroupAndPlace() throws {
    let (window, dashboard) = try a955cWindow()
    let tab = DashboardController.panelID
    let alpha = try #require(dashboard.model.state.leads.first { $0.id == "c-ask" })
    dashboard.model.openChat(alpha)
    window.root.layoutSubtreeIfNeeded()
    // In the chats' group, behind the chat.
    window.dock.controller.openDashboard(page: .needsYou)
    window.root.layoutSubtreeIfNeeded()
    #expect(dashboard.isOpen && dashboard.isInFront)
    // A click on a row of another workspace: its chat opens there, and the Dashboard comes along, in the chats' group.
    let failed = try #require(dashboard.model.state.all.first { $0.id == "c-fail" })
    dashboard.model.openChat(failed)
    window.root.layoutSubtreeIfNeeded()
    #expect(window.work.selected?.workspace.workspaceID == "w-gamma" && window.chat.shown?.chatID == "c-fail")
    #expect(dashboard.isOpen, "the Dashboard stays")
    let group = try #require(window.view.model.group(holding: tab))
    #expect(group.tabs.contains(DockChatHost.panelID("c-fail")), "in the chats' group")
    #expect(group.active == DockChatHost.panelID("c-fail"), "behind the chat that opened")

    // Alone at the right of the chats: it stays alone at their right in the next workspace.
    let chats = group.id
    window.view.change(using: tab) { $0.move(tab, to: chats, edge: .right) }
    window.root.layoutSubtreeIfNeeded()
    dashboard.model.openChat(alpha)
    window.root.layoutSubtreeIfNeeded()
    #expect(window.work.selected?.workspace.workspaceID == "w-alpha")
    let alone = try #require(window.view.model.group(holding: tab))
    #expect(alone.tabs == [tab])
    let placed = window.view.model.placement(in: CGRect(x: 0, y: 0, width: 1000, height: 1000), gap: 0)
    let chatsNow = try #require(window.view.model.groups.first { $0.tabs.contains(DockChatHost.panelID("c-ask")) })
    let mine = try #require(placed.rect(of: alone.id))
    let theirs = try #require(placed.rect(of: chatsNow.id))
    #expect(mine.minX >= theirs.maxX - 0.5, "at the right of the chats")
    // The place it had is the one it keeps.
    #expect(DashboardController.place(in: window.view.model)?.alone == .right)
}

// MARK: - The counts

@MainActor @Test func a955c_theCountsOfNeedYouAgreeAsTheStatusBarCountsThem() throws {
    let (window, dashboard) = try a955cWindow()
    let model = dashboard.model
    // The status bar counts the dots that need you (`AppStatusSource`): one, "Fix the login".
    let statusBar = window.chat.railDots().filter { $0.dot == .needsYou }.count
    #expect(statusBar == 1)
    #expect(model.waitingCount == statusBar, "the page list and the pill")
    #expect(model.count(.needsYou) == statusBar, "the filter")
    #expect(model.state.waiting.map(\.id) == ["c-ask"])
    #expect(DashboardModel.needYou(1) == "1 needs you" && DashboardModel.needYou(2) == "2 need you")
    // "Since you looked" counts what its curve draws: the old chat that finished, whose time is not known, is said
    // apart.
    #expect(model.events.filter { $0.kind == .needs }.count == statusBar)
    #expect(!model.events.contains { $0.id == "c-old" })
    #expect(model.notOnTheCurve == 1)
    // Under the filter "Needs you", only the ones that wait; "Failed" holds the failed one.
    model.filter = .needsYou
    #expect(model.inbox.map(\.id) == ["c-ask"])
    model.filter = .failed
    #expect(model.inbox.map(\.id) == ["c-fail"])
    model.filter = .all
    window.dock.controller.openDashboard(page: .overview)
    window.root.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a955c-shots"), withIntermediateDirectories: true)
    try png.write(to: URL(fileURLWithPath: "/tmp/a955c-shots/test-overview.png"))
}

// MARK: - Names, the wait, the refresh

@MainActor @Test func a955c_twoLeadsOfOneWorkspaceAreNamedByTheirChats() throws {
    let (_, dashboard) = try a955cWindow()
    let leads = dashboard.model.state.leads
    let ask = try #require(leads.first { $0.id == "c-ask" })
    let run = try #require(leads.first { $0.id == "c-run" })
    #expect(ask.name == "Fix the login" && run.name == "Write the docs")
    #expect(ask.task == "bern/w-alpha" && ask.taskIsCode)
    // A lead alone in its workspace keeps the workspace's name.
    #expect(leads.first { $0.id == "c-fail" }?.name == "Gamma")
}

@MainActor @Test func a955c_theWaitShowsOnlyWhenItsStartIsKnown() throws {
    let (_, dashboard) = try a955cWindow()
    let ask = try #require(dashboard.model.state.all.first { $0.id == "c-ask" })
    // Its chat's state is held: the tool call that waits began a minute and a half ago.
    #expect(ask.waitsSinceMs == a955cNowMs - 90_000)
    // The others have no wait known.
    #expect(dashboard.model.state.all.filter { $0.id != "c-ask" }.allSatisfy { $0.waitsSinceMs == nil })
}

@MainActor @Test func a955c_theTabReadsTheAppOnlyWhileInFront() throws {
    let (window, dashboard) = try a955cWindow()
    let alpha = try #require(dashboard.model.state.leads.first { $0.id == "c-ask" })
    dashboard.model.openChat(alpha)
    window.dock.controller.openDashboard(page: .overview)
    window.root.layoutSubtreeIfNeeded()
    #expect(dashboard.isInFront)
    // Behind the chat in its group: a change of the app is not read.
    window.view.change { $0.activate(DockChatHost.panelID("c-ask")) }
    window.root.layoutSubtreeIfNeeded()
    #expect(dashboard.isOpen && !dashboard.isInFront)
    let before = dashboard.model.state
    var hosts = a955cHosts(window.shown.hosts)
    hosts[0].work.chats[1].state = .idle
    let fixed = hosts
    window.chat.hosts = { fixed }
    window.work.hosts = { fixed }
    dashboard.refresh()
    #expect(dashboard.model.state == before)
    // In front again: read at once.
    window.dock.controller.openDashboard()
    window.root.layoutSubtreeIfNeeded()
    #expect(dashboard.model.state != before)
    #expect(dashboard.model.state.all.first { $0.id == "c-run" }?.status != .running)
}

// MARK: - The command bar

@MainActor @Test func a955c_theBarMakesThePagesRowsOncePerOpeningAndMatchesATitleAndItsWordsAsOne() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    palette.open(">", animated: false)
    let made = PaletteController.pageRowsMade
    for text in [">s", ">se", ">sen", ">send", ">send w"] { palette.setText(text) }
    #expect(PaletteController.pageRowsMade == made, "the keys read the rows of this opening")
    palette.close()
    palette.open(">", animated: false)
    #expect(PaletteController.pageRowsMade == made + 1, "a new opening reads them again")
    // A word of the title and a word of the keywords, together: found, as the window's search finds it.
    palette.setText(">send enter")
    #expect(palette.items.contains { $0.label == "Chat: Send with" })
    #expect(PaletteController.settingMatch("send enter", title: "Chat: Send with", more: "enter return keyboard") != nil)
    #expect(PaletteController.settingMatch("send zebra", title: "Chat: Send with", more: "enter return keyboard") == nil)
    palette.close()
}

@MainActor @Test func a955c_twoMachinesWithTheSameNameSayWhichIsWhich() {
    let machines = [(id: "a", name: "Mac mini"), (id: "b", name: "Mac mini"), (id: "c", name: "Studio")]
    // By their kind, where it tells them apart.
    #expect(PaletteController.machineLabels(machines, local: ["a"]) == ["a": "Mac mini (this Mac)", "b": "Mac mini (over Tailscale)", "c": "Studio"])
    // Else by their place in the chip menu.
    #expect(PaletteController.machineLabels(machines, local: []) == ["a": "Mac mini (1)", "b": "Mac mini (2)", "c": "Studio"])
}
