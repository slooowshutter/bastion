import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func a4134Work() -> WorkState {
    var work = WorkState()
    work.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }]
    work.workspaces = [a959Workspace("workspace", "Research")]
    func record(_ id: String, _ status: BNTurnStatus, parent: String = "") -> BNChat {
        var chat = a959Chat(id, "workspace", state: .idle, minutesAgo: 1)
        chat.parentChatID = parent
        chat.lastSeq = 10
        chat.lastTurn.status = status
        chat.lastTurn.seq = 8
        chat.lastTurn.completedMs = chat.activeMs
        return chat
    }
    var lead = record("lead", .completed)
    lead.lastTurn.durationMs = 61_000
    var child = record("child", .failed, parent: "lead")
    child.state = .exited
    var stopped = record("stopped", .interrupted)
    stopped.lastTurn.durationMs = 0
    work.chats = [lead, child, stopped]
    return work
}

@MainActor @Test func a4134_unopenedChildFlowsToHomeAndNeedsYouWithoutCreatingAnActionOrChangingTheRail() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }
    try await withFixApp { app, dock in
        try await a35Until("the original host") { app.hosts["rec-box"]?.state.epoch != nil }
        app.hosts["rec-box"]?.work = a4134Work()
        let followed = app.chat.followedChats
        let panes = Set(app.chat.slots.keys)
        let dots = app.chat.railDots()
        try #require(dots.first(where: { $0.id == "child" })?.dot == .unread)
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .agents, alone: true)
        model.refresh()
        let lead = try #require(model.state.leads.first { $0.id == "lead" })
        let child = try #require(lead.children.first { $0.id == "child" })
        let link = AgentsLink.of(model)
        #expect(child.status == .failed && child.lastTurn?.unopened == true)
        #expect(model.count(.failed) == 1 && model.waitingCount == 0)
        let item = try #require(model.state.asks.first { $0.agent.id == "child" })
        #expect(item.title == "The last turn failed" && item.buttons.isEmpty)
        #expect(item.frontCard == nil && item.before == nil && item.follow == nil)
        #expect(link.action(for: child) == nil && link.action(for: lead) == nil)
        let detail = link.detail(of: child, timeZone: model.timeZone, locale: model.locale)
        #expect(!detail.known && detail.steps.isEmpty && detail.request == nil)
        let home = HomeOverviewData.workspaces(hosts: app.work.hosts(), agents: model.state.all, ports: { _, _ in [] })
        #expect(home.first?.mark == .error)
        @MainActor func line() -> String? {
            board.view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let element = stack.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "agents.turn.outcome" {
                    let value: (() -> Any?)? = element.accessibilityValue
                    return value?() as? String ?? element.accessibilityLabel?()
                }
                stack += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        for (id, expected) in [("lead", "Finished in 1m 1s"), ("stopped", "Stopped · 0s"), ("child", "Failed")] {
            link.pin(id)
            try await a923Until("recorded outcome for \(id)") { line() == expected }
        }
        #expect(app.chat.railDots() == dots)
        #expect(app.chat.followedChats == followed && Set(app.chat.slots.keys) == panes)
        #expect(dock.controller.window?.isVisible != true)
        let captured = try #require(child.lastTurn)
        link.pin("lead")
        #expect(captured.line(for: child, in: model, link: link) == nil)
        try #require(link.pin(child, in: model.state))
        #expect(captured.line(for: child, in: model, link: link) == "Failed")
        app.hosts["rec-box"]?.work.chats[1].nativeSessionID = "replacement"
        #expect(captured.line(for: child, in: model, link: link) == nil)
    }
}

@MainActor @Test func a4134_missingOlderOrConflictingResultsNeverDisplaceCurrentState() async throws {
    try await withFixApp { app, _ in
        try await a35Until("the original host") { app.hosts["rec-box"]?.state.epoch != nil }
        let work = a4134Work()
        let record = work.chats[1]
        app.hosts["rec-box"]?.work = work
        @MainActor func child() throws -> DashboardAgent {
            let state = DashboardController.read(work: app.work, chat: app.chat)
            return try #require(AgentsData.agent(record.chatID, in: state))
        }
        let initial = try child()
        try #require(initial.lastTurn?.unopened == true)
        for change: (inout WorkState) -> Void in [
            { $0.chats[1].clearLastTurn() },
            { $0.chats[1].queued = 1 },
            { $0.chats[1].lastTurn.seq = 11 },
            { $0.chats[1].retry = .init() },
            { $0.workspaces[0].moveID = "in-progress" },
            { $0.workspaces[0].createdMs = record.createdMs + 1 },
            { $0.chats.append(record) },
        ] {
            var changed = work
            change(&changed)
            app.hosts["rec-box"]?.work = changed
            #expect(DashboardLastTurn.read(app.work.hosts(), chat: app.chat)[record.chatID] == nil)
        }
        app.hosts["rec-box"]?.work = work
        let ready = app.chat.isReady
        app.chat.isReady = { _ in false }
        let offline = try child()
        #expect(offline.lastTurn == nil && offline.status != .failed)
        app.chat.isReady = ready
        app.hosts["rec-box"]?.work.chats[1].pendingApprovals = 1
        let waiting = try child()
        #expect(waiting.status == .needsYou && waiting.lastTurn == nil)
        app.hosts["rec-box"]?.work = work
        let samples = A959States()
        app.chat.sampleState = { samples.states[$0] }
        var held = a959Failed(record)
        held.lastSeq = record.lastSeq
        samples.states[record.chatID] = held
        let loaded = try child()
        #expect(loaded.lastTurn?.unopened == false && loaded.status == .failed)
        for change: (inout ChatState) -> Void in [
            { $0.lastSeq += 1 }, { $0.lastSeq -= 1 },
            { $0.chat.nativeSessionID = "other" },
            { $0.chat.createdMs += 1 },
            { $0.chat.lastTurn.status = .completed },
            { $0.entries.removeAll() },
            { $0.approvals = [ChatApproval(itemID: "ask", request: a959Request("ask"))] },
        ] {
            var changed = held
            change(&changed)
            samples.states[record.chatID] = changed
            let result = try child()
            #expect(result.lastTurn == nil)
        }
        held.lastSeq += 1
        held.chat.state = .running
        samples.states[record.chatID] = held
        let running = try child()
        #expect(running.status == .running && running.lastTurn == nil)
        let old = DashboardState(leads: [initial])
        let item = try #require(NeedsYouItem.items(of: old, chat: app.chat, hosts: app.work.hosts()).first)
        #expect(item.title == "The last turn failed" && item.buttons.isEmpty && item.before == nil)
    }
}
