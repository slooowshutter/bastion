import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a4054Window() throws -> (FixtureDock, DashboardController) {
    let (window, dashboard) = try a959Window(A959States()) { chips, states in
        var hosts = a959Hosts(chips, states)
        hosts[0].work.workspaces.removeAll { $0.workspaceID != "w-alpha" }
        let lead = a959Chat("lead", "w-alpha", state: .idle, minutesAgo: 12)
        var first = a959Chat("first", "w-alpha", state: .running, minutesAgo: 3)
        var second = a959Chat("second", "w-alpha", state: .running, minutesAgo: 2)
        first.title = "Review"
        second.title = first.title
        var child = a959Chat("child", "w-alpha", minutesAgo: 2)
        child.parentChatID = second.chatID
        var failed = a959Chat("failed", "w-alpha", state: .idle, minutesAgo: 4)
        let quiet = a959Chat("quiet", "w-alpha", state: .idle, minutesAgo: 10)
        first.createdMs = lead.createdMs + 1
        second.createdMs = first.createdMs + 1
        child.createdMs = second.createdMs + 1
        failed.createdMs = child.createdMs + 1
        hosts[0].work.chats = [lead, first, second, child, failed, quiet]
        states.states = [
            child.chatID: a959Asking(child, said: "Check changes", [a959Request("question")]),
            failed.chatID: a959Failed(failed),
        ]
        return hosts
    }
    let model = dashboard.model
    model.isFixture = true
    model.registeredApp = { nil }
    model.needsYou.send = { _, _, done in Issue.record("Unexpected answer"); done(nil) }
    model.openChat = { _ in Issue.record("Opened a chat instead of showing the agent") }
    model.page = .machines
    model.refresh()
    window.root.layoutSubtreeIfNeeded()
    return (window, dashboard)
}

@MainActor private func a4054Button(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var pending = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let item = pending.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == "dash-open-agent-machine-\(id)" { return item }
        pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4054_narrowMachinesShowsEachActiveSiblingAndOpensTheExactChatInAgents() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let (window, dashboard) = try a4054Window()
            let model = dashboard.model
            model.layout = { layout }
            let link = AgentsLink.of(model)
            let chosen = layout == .classic ? "second" : "child"
            let agent = try #require(AgentsData.agent(chosen, in: model.state))
            let other = try #require(AgentsData.agent("c-fail", in: model.state)?.project?.id)
            try #require(agent.project?.id != other)
            link.focus(other)
            let source = try #require(DashboardMachinesSource.of(model))
            let machines = DashboardMachine.make(facts: source.facts(), hosts: source.hosts(), state: model.state, thisMac: source.thisMac)
            let machine = try #require(DashboardMachinesActions.firstShown(machines))
            let workspace = try #require(machine.workspaces?.first)
            try #require(workspace.lead?.id == "lead")
            let siblings = machine.siblings(in: workspace)
            #expect(siblings.map(\.id) == ["first", "second", "child", "failed"])
            #expect(siblings.map(\.status) == [.running, .running, .needsYou, .failed])
            #expect(DashboardRunningTurn.readings(siblings, in: model).isEmpty)
            let view = dashboard.view
            view.frame = NSRect(x: 0, y: 0, width: 360, height: 1900)
            view.layoutSubtreeIfNeeded()
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4054-\(chosen).png")
            try await a923Until("lead, working, waiting and failed agent buttons") {
                ["lead", "first", "second", "child", "failed"].allSatisfy { a4054Button($0, in: view) != nil }
            }
            #expect(a4054Button("quiet", in: view) == nil)
            let button = try #require(a4054Button(chosen, in: view))
            #expect(button.accessibilityLabel?() == "Open \(agent.name) in Agents")
            let frame = try #require(button.accessibilityFrame?())
            #expect(frame.width >= DashboardMetrics.tile && frame.height >= DashboardMetrics.tile)
            let selected = window.work.selected
            try #require(button.accessibilityPerformPress?() == true)
            try await a923Until("the selected agent in the original project") {
                view.layoutSubtreeIfNeeded()
                return model.page == .agents && link.runToReveal == nil
            }
            #expect(link.projectID == agent.project?.id)
            #expect(link.front(in: link.visible(in: model.state)) == agent)
            #expect(window.work.selected == selected)
        }
    }
}

@MainActor @Test func a4054_machineActivityRejectsOldSelectionsAndReplacedOrAmbiguousRecords() throws {
    let (window, dashboard) = try a4054Window()
    let model = dashboard.model
    let source = try #require(DashboardMachinesSource.of(model))
    let link = AgentsLink.of(model)
    let agent = try #require(AgentsData.agent("second", in: model.state))
    let target = try #require(model.destination(for: agent))
    let initial = window.work.hosts()
    let visit = DashboardMachineActivity(agent.hostID, model: model, source: source) { agent.hostID }
    let other = DashboardMachineActivity(agent.hostID, model: model, source: source) { initial[1].chip.id }
    model.openAgent(agent, target: target, from: source, activity: other)
    #expect(model.page == .machines && link.pinned == nil)
    for change: (inout [WorkHost]) -> Void in [
        { $0[0].work.chats[2].createdMs += 1 },
        { $0[0].work.chats[2].nativeSessionID = "another" },
        { $0[0].work.workspaces[0].state = .moved },
        { $0[0].work.workspaces[0].moveID = "outbound" },
        { $0[0].work.workspaces[0].createdMs += 1 },
        { $0[0].work.projects[0].createdMs += 1 },
        { $0[1].work.chats.append(initial[0].work.chats[2]) },
        { $0.append(initial[0]) },
    ] {
        var changed = initial
        change(&changed)
        window.work.hosts = { [changed] in changed }
        model.openAgent(agent, target: target, from: source, activity: visit)
        #expect(model.page == .machines && link.pinned == nil)
    }
    window.work.hosts = { initial }
    model.cameForward()
    model.openAgent(agent, target: target, from: source, activity: visit)
    #expect(model.page == .machines && link.pinned == nil)
    let fresh = DashboardMachineActivity(agent.hostID, model: model, source: source) { agent.hostID }
    model.openAgent(agent, target: target, from: source, activity: fresh)
    #expect(model.page == .agents && link.pinned == agent.id)
}
