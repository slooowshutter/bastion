import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3212_scopeUsesHostAndProjectBeforeKindAndKeepsUnassignedWorkInAll() throws {
    let bench = try A1712Bench(A959States())
    var hosts = bench.hosts.hosts
    let home = AgentsProject.ID(hostID: hosts[0].chip.id, projectID: "p-app")
    let other = AgentsProject.ID(hostID: hosts[1].chip.id, projectID: "p-app")
    var duplicate = hosts[0].work.projects[0]
    duplicate.projectID = "p-copy"
    hosts[0].work.projects.append(duplicate)
    hosts[1].work.workspaces.append(a959Workspace("w-alpha", "Alpha"))
    let projects = NeedsYouProjects(hosts)
    #expect(projects.choices.count == 3)
    #expect(Set(projects.choices.map(\.title)).count == 3)
    let all = projects.filter(bench.entries, projectID: nil, kind: nil)
    #expect(all.rows == bench.entries)
    #expect(all.todos.count == 2 && all.todos == bench.work.todos)
    let update = try #require(all.todos.last)
    #expect(projects.project(of: .todo(update)) == nil)
    let local = projects.filter(bench.entries, projectID: home, kind: nil)
    #expect(local.waiting.map(\.agent.id) == ["c-engine", "c-wait", "c-five", "c-ask", "c-move"])
    #expect(local.failed.map(\.agent.id) == ["c-mfail"])
    #expect(local.tests.map(\.workspaceID) == ["w-alpha", "w-beta", "w-move"])
    #expect(local.todos.map(\.id) == [NeedsYouKey.setup(home.hostID, "w-fail")])
    let remote = projects.filter(bench.entries, projectID: other, kind: nil)
    #expect(remote.failed.map(\.agent.id) == ["c-fail"])
    #expect(remote.tests.map(\.workspaceID) == ["w-gamma"])
    #expect(remote.rows.count == 2)
    let tests = projects.filter(bench.entries, projectID: home, kind: .test)
    #expect(tests.counts == [.decide: 6, .test: 3, .todo: 1])
    #expect(tests.head == local.head && tests.rest == local.rest)
    #expect(tests.rows == local.tests.map(NeedsYouEntry.test))
    let copy = AgentsProject.ID(hostID: home.hostID, projectID: duplicate.projectID)
    #expect(projects.filter(bench.entries, projectID: copy, kind: nil).rows.isEmpty)
    hosts[0].work.workspaces[0].projectID = "App"
    let orphan = NeedsYouProjects(hosts)
    let signup = try bench.test(home.hostID, "w-alpha", "signup")
    #expect(orphan.project(of: .test(signup)) == nil)
    #expect(orphan.filter(bench.entries, projectID: nil, kind: .test).tests.contains(signup))
}

@MainActor @Test func a3212_onlyTheChiefItemsWithRealWorkspaceLinksJoinAProject() throws {
    let bench = try A3003Bench(A959States())
    let project = AgentsProject.ID(hostID: bench.home, projectID: ChiefSamples.workProjectID)
    let projects = NeedsYouProjects(bench.hosts.hosts)
    let local = projects.filter(bench.entries, projectID: project, kind: .decide)
    #expect(local.chief.map(\.item.itemID) == [ChiefSamples.questionItemID, ChiefSamples.resultItemID])
    #expect(local.rows.count == 2)
    #expect(projects.filter(bench.entries, projectID: project, kind: .test).chief.map(\.item.itemID) == [ChiefSamples.testItemID])
    #expect(projects.filter(bench.entries, projectID: nil, kind: .test).chief.map(\.item.itemID) == [ChiefSamples.testItemID])
    bench.hosts.hosts[0].work.workspaces.removeAll { $0.workspaceID == ChiefSamples.draftedWorkspaceID }
    bench.hosts.items { items in
        for index in items.indices where items[index].itemID == ChiefSamples.testItemID { items[index].workspaceID = "" }
    }
    bench.work.refresh()
    let missing = NeedsYouProjects(bench.hosts.hosts)
    #expect(missing.filter(bench.entries, projectID: nil, kind: .test).chief.count == 1)
    #expect(missing.filter(bench.entries, projectID: project, kind: nil).chief.map(\.item.itemID) == [ChiefSamples.resultItemID])
}

@MainActor @Test func a3212_deletingAnEmptyProjectResetsEvenWhenTheQueueHasNotChanged() throws {
    let bench = try A1712Bench(A959States())
    let before = bench.entries
    var empty = bench.hosts.hosts[0].work.projects[0]
    empty.projectID = "empty"
    bench.hosts.hosts[0].work.projects.append(empty)
    let target = AgentsProject.ID(hostID: bench.hosts.hosts[0].chip.id, projectID: empty.projectID)
    bench.model.focusNeedsYouProject(target, work: bench.work)
    #expect(bench.model.needsYou.projectID == target)
    bench.hosts.hosts[0].work.projects.removeLast()
    bench.model.refresh()
    #expect(bench.entries == before)
    #expect(bench.model.needsYou.projectID == nil)
}

@MainActor @Test func a3212_sidebarAndDashboardShareOnlyLocalProjectsLeavingSelectionsAndCountsAlone() async throws {
    let bench = try A1712Bench(A959States())
    let model = bench.model
    let home = AgentsProject.ID(hostID: bench.hosts.hosts[0].chip.id, projectID: "p-app")
    let other = AgentsProject.ID(hostID: bench.hosts.hosts[1].chip.id, projectID: "p-app")
    let panel = try #require(bench.window.dock.controller.workShell?.view.list as? WorkPanelView)
    let sidebar = panel.sidebar
    sidebar.isHidden = false
    #expect(model.needsYou.sidebar() === sidebar)
    sidebar.hostID = home.hostID
    sidebar.sections = [OrganizationSection(id: "org", name: "Team", projects: [
        ProjectSection(id: home.projectID, name: "App", isGit: true, rows: []),
    ])]
    sidebar.selectedWorkspaceID = "w-alpha"
    sidebar.needsYouCount = model.needsYouPageCount
    let count = model.needsYouPageCount
    let stages = bench.work.state.stages
    var actions: [WorkspaceListAction] = []
    sidebar.onAction = { actions.append($0) }
    sidebar.projectMenu().performActionForItem(at: 2)
    model.followNeedsYouProject(bench.work)
    #expect(model.needsYou.projectID == home)
    model.focusNeedsYouProject(other, work: bench.work)
    #expect(model.needsYou.projectID == other)
    #expect(sidebar.hostID == home.hostID && sidebar.projectID == home.projectID)
    let hidden = try a959Item(bench.dashboard, "c-ask")
    model.setAside(hidden)
    #expect(model.needsYou.later.isEmpty)
    sidebar.projectMenu().performActionForItem(at: 2)
    #expect(model.needsYou.projectID == home)
    #expect(model.nextNeedsYou(after: NeedsYouKey.item(home.hostID, "c-mfail")) == NeedsYouKey.item(home.hostID, "c-move"))
    model.focusNeedsYouProject(nil, work: bench.work)
    #expect(sidebar.projectID == nil && model.needsYou.projectID == nil)
    model.focusNeedsYouProject(home, work: bench.work)
    #expect(sidebar.projectID == home.projectID)
    sidebar.sections = []
    #expect(sidebar.projectID == nil && model.needsYou.projectID == nil)
    #expect(sidebar.selectedWorkspaceID == "w-alpha" && actions.isEmpty)
    #expect(bench.spy.workspaces.isEmpty && bench.spy.updates.isEmpty)
    #expect(sidebar.needsYouCount == count && model.needsYouPageCount == count)
    #expect(bench.work.state.stages == stages)
    model.focusNeedsYouProject(other, work: bench.work)
    bench.hosts.hosts.removeLast()
    bench.work.refresh()
    try await bench.until("host removal resets the live filter") { model.needsYou.projectID == nil }
    model.focusNeedsYouProject(other, work: bench.work)
    #expect(model.needsYou.projectID == nil)
}

@MainActor @Test func a3212_aHiddenCardOrOneWhoseWorkspaceMovedCannotSendAnAnswer() async throws {
    let box = A959States()
    let bench = try A3003Bench(box)
    let project = AgentsProject.ID(hostID: bench.home, projectID: ChiefSamples.workProjectID)
    let question = try bench.chief(ChiefSamples.questionItemID)
    try await bench.front(question.item.itemID, box)
    bench.model.focusNeedsYouProject(project, work: bench.work)
    #expect(!bench.model.needsYouArmed(question.id))
    try await bench.front(question.item.itemID, box)
    #expect(bench.model.needsYou.picked == question.id)
    let index = try #require(bench.hosts.hosts[0].work.workspaces.firstIndex { $0.workspaceID == question.item.workspaceID })
    bench.hosts.hosts[0].work.workspaces[index].projectID = "p-app"
    #expect(!bench.model.needsYouArmed(question.id))
    #expect(!bench.work.answer(question, choiceID: "eur"))
    #expect(bench.work.sending.isEmpty && bench.work.doneToday.isEmpty)
    bench.hosts.hosts[0].work.workspaces[index].projectID = project.projectID
    let other = AgentsProject.ID(hostID: bench.hosts.hosts[1].chip.id, projectID: "p-app")
    bench.model.focusNeedsYouProject(other, work: bench.work)
    #expect(!bench.work.answer(question, choiceID: "eur"))
    try await bench.until("only the other Mac's failure remains") {
        bench.model.needsYou.picked == NeedsYouKey.item(other.hostID, "c-fail")
    }
    #expect(bench.work.sending.isEmpty && bench.work.doneToday.isEmpty)
}

@MainActor @Test func a3212_aDelayedAnswerJoinsDoneTodayWithoutTakingTheNewProjectSelection() async throws {
    let box = A959States()
    let host = try await A929Host()
    await a3003Engine(host)
    do {
        let bench = try A3003Bench(box, connection: host.connection)
        let project = AgentsProject.ID(hostID: bench.home, projectID: ChiefSamples.workProjectID)
        bench.model.focusNeedsYouProject(project, work: bench.work)
        let question = try bench.chief(ChiefSamples.questionItemID)
        try await bench.front(question.item.itemID, box)
        await host.host.hold { if case .answerChiefItem? = $0.body { true } else { false } }
        #expect(bench.work.answer(question, choiceID: "eur"))
        try await a35Until("the host got the answer") { await a3003Answers(host).count == 1 }
        let other = AgentsProject.ID(hostID: bench.hosts.hosts[1].chip.id, projectID: "p-app")
        let pinned = NeedsYouKey.item(other.hostID, "c-fail")
        bench.model.focusNeedsYouProject(other, work: bench.work)
        try await bench.until("the other project is in front") { bench.model.needsYou.picked == pinned }
        #expect(bench.work.sending[question.id] != nil)
        #expect(!bench.work.answer(question, choiceID: "usd"))
        await host.host.release()
        try await bench.until("done") { bench.work.sending.isEmpty }
        #expect(bench.work.doneToday.map(\.how) == ["Euros"])
        #expect(bench.model.needsYou.picked == pinned)
        #expect(bench.model.needsYou.projectID == other)
        #expect(await a3003Answers(host).count == 1)
    } catch {
        await host.host.release()
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor
private func a3212Find(_ bench: A3003Bench, label: String, press: Bool = false) -> Bool {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    bench.layout()
    var stack: [AnyObject] = [bench.dashboard.view]
    while let node = stack.popLast() {
        if node.accessibilityLabel?() == label, !press || node.accessibilityPerformPress?() == true { return true }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return false
}

@MainActor @Test func a3212_theAccessiblePickerKeepsKindAndPinUntilResetInBothLayouts() async throws {
    let bench = try A3003Bench(A959States(), size: NSSize(width: 900, height: 900))
    let model = bench.model
    let project = AgentsProject.ID(hostID: bench.home, projectID: ChiefSamples.workProjectID)
    let total = model.needsYouPageCount
    let test = bench.key(ChiefSamples.testItemID)
    try #require(a3212Find(bench, label: "Test 1", press: true))
    try await bench.until("Chief's test is selected") { model.needsYou.picked == test }
    model.focusNeedsYouProject(project, work: bench.work)
    for wide in [false, true] {
        if wide {
            let group = try #require(bench.window.view.model.group(holding: DashboardController.panelID)).id
            bench.window.view.change { $0.maximize(group) }
            bench.window.dock.controller.window?.setContentSize(NSSize(width: 1512, height: 945))
        }
        let view = bench.dashboard.view
        try await bench.until("scoped controls are visible") {
            (view.bounds.width >= NeedsYouMetrics.splitFrom) == wide && a3212Find(bench, label: "Decide 2")
        }
        #expect(a3212Find(bench, label: "Filter Needs you by project"))
        #expect(model.needsYou.picked == test && model.needsYouPageCount == total)
        let png = try Snapshotter.png(of: view, size: view.bounds.size, scale: 1)
        Attachment.record(png, named: "a3212-\(wide ? "wide" : "narrow").png")
        #expect(inkShare(of: png, background: model.look.tokens.work.color()) > 0.005)
    }
    let empty = AgentsProject.ID(hostID: bench.home, projectID: "p-app")
    model.focusNeedsYouProject(empty, work: bench.work)
    try await bench.until("this project has no tests") { model.needsYou.picked == nil }
    try #require(a3212Find(bench, label: "Show everything", press: true))
    try await bench.until("all projects and all kinds") {
        model.needsYou.projectID == nil && model.needsYou.picked == bench.entries.first?.id
    }
    #expect(model.needsYouPageCount == total)
}
