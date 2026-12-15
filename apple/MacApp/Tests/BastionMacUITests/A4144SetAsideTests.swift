import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4144Scene(
    _ page: DashboardPageID = .agents, reject: Bool = false,
    _ test: @MainActor (AppModel, DashboardModel, DashboardAgent, Shared<[BNCheckedChatAction]>) async throws -> Void
) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }
    let calls = Shared<[BNCheckedChatAction]>([])
    try await withFixApp(answer: { command in
        guard case .checkedChatAction(let check) = command.body else { return nil }
        calls.change { $0.append(check) }
        if reject { return a35Error(.failedPrecondition, "Private details of the chat") }
        return .done(BNDone())
    }) { app, dock in
        try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.state.epoch != nil }
        let workspace = BastionID.make()
        var work = WorkState()
        work.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }]
        work.workspaces = [a959Workspace(workspace, "Research")]
        var record = a959Chat(BastionID.make(), workspace, state: .exited, minutesAgo: 1)
        record.lastSeq = 10
        record.lastTurn.status = .failed
        record.lastTurn.seq = 8
        record.lastTurn.completedMs = record.activeMs
        record.failureSetAside = false
        work.chats = [record]
        app.hosts["rec-box"]?.work = work
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.announcements.foreground = { _ in true }
        model.announcements.receiptWindow = { _ in true }
        model.announcements.announce = { _, _ in Issue.record("Unexpected announcement") }
        model.announcements.showReceipt = { _, _ in Issue.record("Unexpected notification") }
        dock.controller.openDashboard(page: page, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        board.view.window?.makeFirstResponder(nil)
        let agent = try #require(model.state.leads.first)
        if page == .agents { AgentsLink.of(model).pin(agent.id) }
        try #require(agent.lastTurn?.eligibleFailure == record)
        try await a923Until("the explicit Set aside control") {
            a4144Node(in: model)?.isAccessibilityEnabled?() == true
        }
        try #require(calls.value.isEmpty)
        try await test(app, model, agent, calls)
        #expect(dock.controller.window?.isVisible != true)
    }
}

@MainActor private func a4144Node(_ id: String = "dashboard.agents.setAside", in model: DashboardModel) -> AnyObject? {
    guard let view = model.owner?.dashboard?.view else { return nil }
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let element = stack.popLast() {
        guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
        if element.accessibilityIdentifier?() == id { return element }
        stack += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4144_onlyTheExactHostMarkMovesTheFailureToDoneWithoutChangingTheChat() async throws {
    try await a4144Scene { app, model, agent, calls in
        let record = try #require(agent.lastTurn?.eligibleFailure)
        let dots = app.chat.railDots()
        let followed = app.chat.followedChats
        let observed = try #require(AgentsSetAsideTarget(agent, in: model))
        let generation = try #require(await observed.failure.machine.connection.chatActionGeneration)
        try #require(a4144Node(in: model)?.accessibilityPerformPress?() == true)
        try await a923Until("receipt while the host still reports the failure") {
            model.setAsideCalls[agent.chatKey]?.waiting == false
                && a4144Node("dashboard.agents.setAsideStatus", in: model) != nil
        }
        var expected = BNCheckedChatAction()
        expected.expected = record
        expected.setFailureAside = true
        #expect(calls.value == [expected])
        #expect(model.setAsideCalls[agent.chatKey]?.error == nil)
        #expect(!model.setAsideFailure(agent, observed: observed, generation: generation))
        #expect(model.count(.failed) == 1 && model.atWorkFailures == [agent] && model.needsYouCount == 1)
        #expect(a4144Node(in: model)?.isAccessibilityEnabled?() == false)
        model.page = .needsYou
        try await a923Until("the same receipt in Needs You") {
            a4144Node("dashboard.agents.setAsideStatus", in: model) != nil
                && a4144Node(in: model)?.isAccessibilityEnabled?() == false
        }
        let next = try #require(AgentsSetAsideTarget(agent, in: model))
        #expect(!model.setAsideFailure(agent, observed: next, generation: generation))
        app.hosts["rec-box"]?.work.chats[0].failureSetAside = true
        model.refresh()
        let done = try #require(model.state.leads.first)
        #expect(done.status == .done && done.lastTurn?.setAside == true)
        #expect(done.lastTurn?.outcome == record.lastTurn)
        #expect(model.count(.failed) == 0 && model.atWorkFailures.isEmpty && model.needsYouCount == 0)
        model.page = .agents
        let link = AgentsLink.of(model)
        try #require(link.pin(done, in: model.state))
        try await a923Until("the failure is still in the agent's history") {
            return a4144Node("agents.turn.outcome", in: model) != nil
                && done.lastTurn?.line(for: done, in: model, link: link) == "Failed · Set aside"
                && a4144Node(in: model) == nil
        }
        #expect(app.chat.railDots() == dots && app.chat.followedChats == followed)
        #expect(calls.value == [expected])
        app.hosts["rec-box"]?.work.chats[0].lastTurn.seq += 1
        app.hosts["rec-box"]?.work.chats[0].failureSetAside = false
        model.refresh()
        try await a923Until("a later failure has its own action") { a4144Node(in: model)?.isAccessibilityEnabled?() == true }
        #expect(model.count(.failed) == 1 && model.needsYouCount == 1 && calls.value == [expected])
    }
}

@MainActor @Test func a4144_needsYouDeclinedRequestKeepsTheFailureAndSafeFeedback() async throws {
    try await a4144Scene(.needsYou, reject: true) { _, model, agent, calls in
        let observed = try #require(AgentsSetAsideTarget(agent, in: model))
        let generation = try #require(await observed.failure.machine.connection.chatActionGeneration)
        try #require(a4144Node(in: model)?.accessibilityPerformPress?() == true)
        try await a923Until("the host's refusal") {
            model.setAsideCalls[agent.chatKey]?.error != nil
                && a4144Node("dashboard.agents.setAsideStatus", in: model) != nil
        }
        #expect(model.setAsideCalls[agent.chatKey]?.error == "The chat changed. Open its log to check the current turn.")
        #expect(model.state.asks.first?.agent == agent && model.count(.failed) == 1)
        #expect(!model.setAsideFailure(agent, observed: observed, generation: generation))
        #expect(calls.value.count == 1)
    }
}

@MainActor @Test func a4144_rechecksSelectionMachineAndChatBeforeTheQueueSends() async throws {
    try await a4144Scene { app, model, agent, calls in
        let observed = try #require(AgentsSetAsideTarget(agent, in: model))
        let generation = try #require(await observed.failure.machine.connection.chatActionGeneration)
        let original = try #require(app.hosts[agent.hostID])
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.chats[0].clearFailureSetAside() }, { $0.work.chats[0].failureSetAside = true },
            { $0.work.chats[0].nativeSessionID = "new" }, { $0.work.chats[0].lastTurn.seq += 1 },
            { $0.work.chats[0].lastSeq += 1 }, { $0.work.chats[0].queued = 1 },
            { $0.work.chats[0].pendingApprovals = 1 }, { $0.work.chats[0].state = .running },
            { $0.work.chats[0].parentChatID = BastionID.make() }, { $0.work.workspaces[0].createdMs += 1 },
            { $0.work.workspaces[0].state = .moving }, { $0.state.epoch = nil }, { $0.welcomeHostID = "other" },
            { $0.connectionState = .disconnected }, { $0.state.epoch = 2 },
        ] {
            var changed = original
            change(&changed)
            app.hosts[agent.hostID] = changed
            #expect(!model.setAsideFailure(agent, observed: observed, generation: generation))
            app.hosts[agent.hostID] = original
        }
        let ready = app.chat.isReady
        app.chat.isReady = { _ in false }
        #expect(!model.setAsideFailure(agent, observed: observed, generation: generation))
        app.chat.isReady = ready
        try #require(model.setAsideFailure(agent, observed: observed, generation: generation))
        let link = AgentsLink.of(model)
        try #require(link.pin(agent, in: model.state))
        try await a923Until("the visit changed before the request left") { model.setAsideCalls[agent.chatKey]?.unsent == true }
        #expect(!model.setAsideFailure(agent, observed: observed, generation: generation))
        let current = try #require(AgentsSetAsideTarget(agent, in: model))
        try #require(model.setAsideFailure(agent, observed: current, generation: generation + 1))
        try await a923Until("the connection generation changed") { model.setAsideCalls[agent.chatKey]?.unsent == true }
        #expect(calls.value.isEmpty)
        app.hosts[agent.hostID]?.work.chats[0].clearFailureSetAside()
        model.refresh()
        try await a923Until("no action on older hosts") { a4144Node(in: model) == nil }
        #expect(model.count(.failed) == 1 && model.needsYouCount == 1)
        var record = original.work.chats[0]
        record.failureSetAside = true
        app.hosts[agent.hostID]?.work.chats[0] = record
        var held = a959Failed(record)
        held.lastSeq = record.lastSeq
        held.queue = [ChatQueuedPrompt(id: "new", blocks: [], cut: false, state: .accepted)]
        let starting = held
        app.chat.sampleState = { $0 == agent.id ? starting : nil }
        model.refresh()
        #expect(model.state.leads.first?.status == .failed && model.state.leads.first?.lastTurn == nil)
        held.queue = []
        held.chat.state = .running
        held.lastSeq = record.lastSeq + 1
        app.chat.sampleState = { $0 == agent.id ? held : nil }
        model.refresh()
        #expect(model.state.leads.first?.status == .running && model.state.leads.first?.lastTurn == nil)
        app.hosts[agent.hostID]?.work.chats[0].pendingApprovals = 1
        app.chat.sampleState = { _ in nil }
        model.refresh()
        #expect(model.state.leads.first?.status == .needsYou && model.state.leads.first?.lastTurn == nil)
        #expect(calls.value.isEmpty)
    }
}

@MainActor @Test func a4144_aDefiniteRefusalAllowsAFreshPressOnlyAfterTheDisplayedRecordChanges() async throws {
    try await a4144Scene(.needsYou, reject: true) { app, model, agent, calls in
        let first = try #require(AgentsSetAsideTarget(agent, in: model))
        let generation = try #require(await first.failure.machine.connection.chatActionGeneration)
        try #require(model.setAsideFailure(agent, observed: first, generation: generation))
        try await a923Until("host rejected only the old record") {
            model.setAsideCalls[agent.chatKey]?.staleRecord == true
        }
        let uncertain = AgentsSetAsideCall(expected: first.failure.record, host: first.failure.machine.welcome)
        #expect(!model.setAsideFailure(agent, observed: first, generation: generation))
        app.hosts["rec-box"]?.work.chats[0].lastSeq += 1
        model.refresh()
        try await a923Until("a fresh observation replaces the refused one") {
            a4144Node(in: model)?.isAccessibilityEnabled?() == true
        }
        let current = try #require(model.state.asks.first?.agent)
        let updated = try #require(AgentsSetAsideTarget(current, in: model))
        #expect(uncertain.matches(updated.failure))
        #expect(calls.value.count == 1)
        #expect(!model.setAsideFailure(agent, observed: first, generation: generation))
        try #require(model.setAsideFailure(current, observed: updated, generation: generation))
        try await a923Until("second explicit request") { calls.value.count == 2 }
        #expect(calls.value.last?.expected.lastSeq == updated.failure.record.lastSeq)
    }
}
