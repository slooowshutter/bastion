import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4303Tree(
    _ test: @MainActor (AppModel, DashboardController, AgentsLink, DashboardAgent) async throws -> Void
) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }
    try await withFixApp { app, dock in
        let host = "rec-box"
        try await a35Until("the in-memory Mac") { app.hosts[host]?.state.epoch != nil }
        var work = WorkState()
        let workspace = BastionID.make()
        work.projects = [.with {
            $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git; $0.icon.lookedMs = a959NowMs
        }]
        work.workspaces = [a959Workspace(workspace, "Research")]
        work.chats = [BNTurnStatus.interrupted, .completed].map { status in
            var chat = a959Chat(BastionID.make(), workspace, state: .idle, minutesAgo: 1)
            chat.lastSeq = 10
            chat.lastTurn.status = status
            chat.lastTurn.seq = 8
            chat.lastTurn.completedMs = chat.activeMs
            return chat
        }
        app.hosts[host]?.work = work
        let watches = app.chat.followedChats
        let panes = Set(app.chat.slots.keys)
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .agents, alone: true)
        model.refresh()
        let link = AgentsLink.of(model)
        let agent = try #require(AgentsData.agent(work.chats[0].chatID, in: model.state))
        let other = try #require(AgentsData.agent(work.chats[1].chatID, in: model.state))
        try #require(agent.lastTurn?.unopened == true)
        try #require(link.pin(other, in: model.state))
        try await a923Until("the visible Agents tree") {
            dock.rootView.layoutSubtreeIfNeeded()
            return link.arming.onScreen && link.accessCover?.covered == false && link.chat === app.chat
        }
        try await test(app, board, link, agent)
        #expect(app.chat.followedChats == watches && Set(app.chat.slots.keys) == panes)
        #expect(dock.controller.window?.isVisible == false && dock.controller.window?.isKeyWindow == false)
    }
}

@MainActor private func a4303Label(_ id: String, in board: DashboardController) -> String? {
    board.view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [board.view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == AgentsID.card(id) { return node.accessibilityLabel?() }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4303_unselectedInterruptedCardRetiresWhenAnotherTurnFinishes() async throws {
    try await a4303Tree { app, board, link, agent in
        let model = board.model
        let pinned = link.pinned
        let dots = app.chat.railDots()
        try #require(pinned != agent.id)
        try await a923Until("the stopped card") { a4303Label(agent.id, in: board) == agent.name + ", Stopped" }
        #expect(DashboardLastTurn.stopped(model.state.all, in: model, link: link) == [agent.id])
        #expect(model.count(.failed) == 0 && model.waitingCount == 0)
        #expect(agent.status == .idle || agent.status == .done)
        #expect(app.chat.railDots() == dots && link.pinned == pinned)
        app.hosts[agent.hostID]?.work.chats[0].lastTurn.status = .completed
        model.refresh()
        try await a923Until("the current card without the old stop") {
            a4303Label(agent.id, in: board) == agent.name + ", " + agent.status.word
        }
        #expect(link.pinned == pinned)
        app.hosts[agent.hostID]?.work.chats[0].lastTurn.status = .maxTurns
        model.refresh()
        #expect(AgentsData.agent(agent.id, in: model.state)?.lastTurn?.outcome.status == .maxTurns)
        #expect(DashboardLastTurn.stopped(model.state.all, in: model, link: link).isEmpty)
        app.hosts[agent.hostID]?.work.chats[0].lastTurn.status = .failed
        app.hosts[agent.hostID]?.work.chats[0].failureSetAside = true
        model.refresh()
        #expect(AgentsData.agent(agent.id, in: model.state)?.lastTurn?.setAside == true)
        #expect(DashboardLastTurn.stopped(model.state.all, in: model, link: link).isEmpty)
    }
}

@MainActor @Test func a4303_unverifiedStaleOrCompetingStateDoesNotReportAStop() async throws {
    try await a4303Tree { app, board, link, agent in
        let model = board.model
        let host = try #require(app.hosts[agent.hostID])
        @MainActor func showsStop() -> Bool {
            DashboardLastTurn.stopped([agent], in: model, link: link).contains(agent.id)
        }
        try #require(showsStop())
        for edit: (inout AppModel.Host) -> Void in [
            { $0.work.chats[0].clearLastTurn() }, { $0.work.chats[0].lastTurn.status = .maxTurns },
            { $0.work.chats[0].lastTurn.status = .failed }, { $0.work.chats[0].lastTurn.seq += 1 },
            { $0.work.chats[0].pendingApprovals = 1 }, { $0.work.chats[0].state = .running },
            { $0.work.chats[0].queued = 1 }, { $0.work.chats[0].retry = .init() },
            { $0.work.chats[0].nativeSessionID = "another" }, { $0.work.workspaces[0].moveID = "moving" },
            { $0.work.chats.append(host.work.chats[0]) }, { $0.connectionState = .disconnected }
        ] {
            var changed = host
            edit(&changed)
            app.hosts[agent.hostID] = changed
            #expect(!showsStop())
        }
        app.hosts[agent.hostID] = host
        try #require(showsStop())
        link.disappeared()
        #expect(!showsStop())
    }
}
