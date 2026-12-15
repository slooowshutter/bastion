import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3601Window(_ box: A959States, page: DashboardPageID) throws -> (FixtureDock, DashboardController) {
    let (window, dashboard) = try a959Window(box) { chips, states in
        var hosts = a959Hosts(chips, states)
        states.states["c-fail"] = nil
        hosts[0].work.workspaces.removeAll { $0.workspaceID != "w-alpha" }
        hosts[0].work.chats.removeAll { $0.chatID != "c-ask" }
        var child = a959Chat("c-child", "w-alpha", state: .running, minutesAgo: 1)
        child.parentChatID = "c-ask"
        hosts[0].work.chats.append(child)
        return hosts
    }
    let model = dashboard.model
    model.isFixture = true
    model.registeredApp = { nil }
    model.needsYou.send = { _, _, done in Issue.record("Unexpected answer"); done(nil) }
    model.openChat = { _ in Issue.record("Unexpected chat activation") }
    model.page = page
    model.refresh()
    window.root.layoutSubtreeIfNeeded()
    return (window, dashboard)
}

@MainActor private func a3601Node(_ label: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityLabel?() == label { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3601_timelineAndMachinesRenderAndSelectTheExactLeadEvenWhenFiltered() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let page: DashboardPageID = layout == .classic ? .overview : .machines
            let (window, dashboard) = try a3601Window(A959States(), page: page)
            let model = dashboard.model
            model.layout = { layout }
            let link = AgentsLink.of(model)
            let agent = try #require(AgentsData.agent("c-ask", in: model.state))
            let other = try #require(AgentsData.agent("c-fail", in: model.state)?.project?.id)
            let project = try #require(agent.project?.id)
            try #require(project != other)
            link.focus(other)
            let source = page == .overview ? "timeline" : "machine"
            let label = "Open Alpha in Agents"
            let view = dashboard.view
            view.frame = NSRect(x: 0, y: 0, width: 360, height: 1450)
            view.layoutSubtreeIfNeeded()
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3601-\(source).png")
            try await a923Until("At work in the narrow header") { a3601Node("At work: 1 running, 1 need you", in: view) != nil }
            try await a923Until("a keyboard accessible \(source) action") { a3601Node(label, in: view) != nil }
            let button = try #require(a3601Node(label, in: view))
            let frame = try #require(button.accessibilityFrame?())
            #expect(frame.width >= DashboardMetrics.tile && frame.height >= DashboardMetrics.tile)
            let selection = window.work.selected
            try #require(button.accessibilityPerformPress?() == true)
            try await a923Until("Agents reveals the actual lead") {
                view.layoutSubtreeIfNeeded()
                return model.page == .agents && link.runToReveal == nil
            }
            #expect(link.projectID == project)
            #expect(link.front(in: link.visible(in: model.state)) == agent)
            #expect(window.work.selected == selection)
            model.page = .machines
            view.layoutSubtreeIfNeeded()
            model.page = .agents
            view.layoutSubtreeIfNeeded()
            #expect(link.front(in: link.visible(in: model.state)) == agent)
        }
    }
}

@MainActor private func a3601Index(_ id: String, in menu: NSMenu) throws -> Int {
    try #require(menu.items.firstIndex { $0.identifier?.rawValue == "dash-open-agent-at-work-\(id)" })
}

@MainActor @Test func a3601_atWorkOpensTheActualChildAndRestartsArmingWhenAlreadyInAgents() async throws {
    let box = A959States()
    let (window, dashboard) = try a3601Window(box, page: .agents)
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let lead = try #require(AgentsData.agent("c-ask", in: model.state))
    let child = try #require(AgentsData.agent("c-child", in: model.state))
    try #require(child.parentID == lead.id)
    link.clock = { box.uptime }
    link.appeared()
    link.pin(lead.id)
    let place = CGRect(x: 0, y: 0, width: 200, height: 150)
    link.saw(place, in: place)
    box.advance(link.armDelay + 1)
    try #require(link.arming.isArmed)
    let menu = model.makeAtWorkMenu()
    let index = try a3601Index(child.id, in: menu)
    let button = menu.items[index]
    #expect(button.isEnabled && button.title == "Open in Agents · \(child.name)")
    menu.performActionForItem(at: index)
    #expect(!link.arming.isArmed)
    #expect(link.projectID == nil && link.front(in: model.state) == child)
    try await a923Until("the visible Agents page handles the new reveal") {
        window.root.layoutSubtreeIfNeeded()
        return link.runToReveal == nil
    }
    model.page = .machines
    model.page = .agents
    #expect(link.front(in: model.state) == child)
}

@MainActor @Test func a3601_contextActionsAreDistinctAndAnOldMenuCannotNavigate() throws {
    let (window, dashboard) = try a3601Window(A959States(), page: .overview)
    defer { withExtendedLifetime(window) {} }
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let agent = try #require(AgentsData.agent("c-ask", in: model.state))
    let old = model.makeAtWorkMenu()
    let fresh = model.makeAtWorkMenu()
    old.performActionForItem(at: try a3601Index(agent.id, in: old))
    #expect(model.page == .overview && link.pinned == nil)
    var opened: [DashboardAgent] = []
    model.openChat = { opened.append($0) }
    let index = try a3601Index(agent.id, in: fresh)
    fresh.performActionForItem(at: index - 1)
    fresh.performActionForItem(at: index)
    #expect(opened == [agent] && model.page == .overview && link.pinned == nil)
    let blocks: [@MainActor () -> Void] = [{ model.cameForward() }, { model.page = .machines }, { model.needsYou.windowHidden = true }]
    for block in blocks {
        let menu = model.makeAtWorkMenu()
        block()
        menu.performActionForItem(at: try a3601Index(agent.id, in: menu))
        #expect(link.pinned == nil && model.page != .agents)
    }
}

@MainActor @Test func a3601_anOldMenuRejectsAMovedMissingReplacedOrAmbiguousChat() throws {
    let box = A959States()
    let (window, dashboard) = try a3601Window(box, page: .machines)
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let agent = try #require(AgentsData.agent("c-ask", in: model.state))
    let other = try #require(AgentsData.agent("c-fail", in: model.state)?.project?.id)
    link.focus(other)
    let initial = window.work.hosts()
    let changes: [(inout [WorkHost]) -> Void] = [
        { $0[0].work.workspaces[0].state = .moved },
        { $0[0].work.workspaces[0].state = .moving },
        { $0[0].work.workspaces.removeAll() },
        { $0[0].work.workspaces[0].createdMs += 1 },
        { $0[0].work.projects[0].createdMs += 1 },
        { $0[0].work.chats[0].createdMs += 1 },
        { $0[0].work.chats[0].nativeSessionID = "another" },
        { $0[0].work.chats.removeFirst() },
        { hosts in hosts.append(initial[0]) },
        { hosts in hosts[1].work.chats.append(initial[0].work.chats[0]) },
    ]
    for change in changes {
        window.work.hosts = { initial }
        let menu = model.makeAtWorkMenu()
        var changed = initial
        change(&changed)
        window.work.hosts = { [changed] in changed }
        menu.performActionForItem(at: try a3601Index(agent.id, in: menu))
        #expect(model.page == .machines && link.projectID == other && link.pinned == nil)
    }
    window.work.hosts = { initial }
    let old = model.makeAtWorkMenu()
    box.states[agent.id]?.chat.createdMs += 1
    old.performActionForItem(at: try a3601Index(agent.id, in: old))
    #expect(model.page == .machines && link.projectID == other && link.pinned == nil)
}

@MainActor @Test func a3601_replacingAConnectionInvalidatesTheDrawnDestination() async throws {
    let (window, dashboard) = try a3601Window(A959States(), page: .machines)
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let first = try await a923Connect(A923Host())
    let second: Connection
    do {
        second = try await a923Connect(A923Host())
    } catch {
        await first.stop()
        throw error
    }
    window.chat.connection = { _ in first }
    model.refresh()
    let old = model.makeAtWorkMenu()
    window.chat.connection = { _ in second }
    model.refresh()
    do {
        old.performActionForItem(at: try a3601Index("c-ask", in: old))
        #expect(model.page == .machines && link.pinned == nil)
        let fresh = model.makeAtWorkMenu()
        fresh.performActionForItem(at: try a3601Index("c-ask", in: fresh))
        #expect(model.page == .agents && link.pinned == "c-ask")
    } catch {
        await first.stop()
        await second.stop()
        throw error
    }
    await first.stop()
    await second.stop()
}
