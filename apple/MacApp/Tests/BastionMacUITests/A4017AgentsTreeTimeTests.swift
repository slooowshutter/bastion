import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct TreeClock17 {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let stamp: UInt64 = 1_800_000_000_000
    let workspace = BastionID.make()
    let lead = BastionID.make()
    let helper = BastionID.make()

    var snapshot: BNHostSnapshot {
        let project = BastionID.make(), org = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.kind = .git
                $0.name = "Calendar"; $0.createdMs = stamp - 300_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Schedule"
                $0.state = .ready; $0.createdMs = stamp - 240_000
            }]
            state.chats = [lead, helper].map { id in
                .with {
                    $0.chatID = id; $0.workspaceID = workspace; $0.agent = "codex"
                    $0.parentChatID = id == lead ? "" : lead
                    $0.title = id == lead ? "Update calendar" : "Check dates"
                    $0.state = .running; $0.lastSeq = 2
                    $0.createdMs = stamp - 180_000
                    $0.turnStartedMs = stamp - (id == lead ? 30_000 : 5_000)
                    $0.activeMs = stamp - (id == lead ? 10_000 : 3_000)
                }
            }
        }
    }
}

@MainActor private struct Tree17 {
    let clock: TreeClock17
    let app: AppModel
    let board: DashboardController
    var model: DashboardModel { board.model }
    var link: AgentsLink { AgentsLink.of(model) }

    func draw(_ seconds: TimeInterval) {
        model.clock = { [clock] in clock.now.addingTimeInterval(seconds) }
        model.refresh()
        board.view.layoutSubtreeIfNeeded()
    }

    func node(_ agent: String, _ part: String = "") -> AnyObject? {
        let id = AgentsID.card(agent) + part
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func elapsed(_ id: String) -> String? {
        guard let item = node(id, ".elapsed") else { return nil }
        if let label = item.accessibilityLabel?(), !label.isEmpty { return label }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String
    }
}

@MainActor private func withTree17(_ test: @MainActor (Tree17) async throws -> Void) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    let clock = TreeClock17()
    let requests = Shared<[BNCommand]>([])
    try await withFixApp(snapshot: clock.snapshot, answer: { command in
        requests.change { $0.append(command) }
        return nil
    }) { app, dock in
        try await a35Until("both running chats") { app.work.hosts().first?.work.chats.count == 2 }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let scene = Tree17(clock: clock, app: app, board: board)
        scene.model.registeredApp = { [weak app] in app }
        scene.model.openChat = { _ in Issue.record("Reading the clock opened a chat") }
        dock.controller.window?.setContentSize(NSSize(width: 1060, height: 1500))
        dock.controller.openDashboard(page: .agents)
        dock.rootView.layoutSubtreeIfNeeded()
        app.hosts["rec-box"]?.clockOffset = 60
        scene.draw(0)
        let lead = try #require(AgentsData.agent(clock.lead, in: scene.model.state))
        try #require(scene.link.pin(lead, in: scene.model.state))
        let turns = DashboardRunningTurn.readings(scene.model.state.all, in: scene.model)
        try #require(turns[clock.lead]?.elapsed == "1m 30s")
        try #require(turns[clock.helper]?.elapsed == "1m 5s")
        try await a923Until("both cards in the live tree") {
            dock.rootView.layoutSubtreeIfNeeded()
            return scene.node(clock.lead) != nil && scene.node(clock.helper) != nil
        }
        try #require(scene.elapsed(clock.lead) == "Turn started 1m 30s ago · Includes waits")
        try #require(scene.elapsed(clock.helper) == "Turn started 1m 5s ago · Includes waits")
        try await a923Until("the Calendar project icon lookup") {
            requests.value.contains { command in
                if case .listProjectIcons = command.body { return true }
                return false
            }
        }
        let watches = app.chat.followedChats
        let sent = requests.value.count
        try await test(scene)
        #expect(app.chat.followedChats == watches)
        #expect(requests.value.count == sent)
    }
}

@MainActor @Test func a4017_narrowCardsKeepActivityFoldAndSelectionWhileTheClockAdvances() async throws {
    try await withTree17 { scene in
        let lead = scene.clock.lead, child = scene.clock.helper
        let target = try #require(scene.model.agentTargets[lead])
        let visit = scene.link.accessVisit
        #expect(scene.board.view.bounds.width < DashboardAgentsMetrics.sideFrom)
        #expect(scene.node(lead, ".activity") != nil)
        #expect(scene.node(lead)?.isAccessibilitySelected?() == true)
        scene.draw(60)
        try await a923Until("both durations move with the dashboard") {
            scene.elapsed(lead) == "Turn started 2m 30s ago · Includes waits"
                && scene.elapsed(child) == "Turn started 2m 5s ago · Includes waits"
        }
        #expect(scene.model.agentTargets[lead] == target && scene.link.accessVisit == visit)
        let helper = try #require(AgentsData.agent(child, in: scene.model.state))
        try await a923Until("the active dashboard accepts this child") {
            AgentsTreeKeys(helper, in: scene.model, link: scene.link).press(visible: true) { _ in }
        }
        try #require(scene.node(child)?.accessibilityPerformPress?() == true)
        try await a923Until("child selected") { scene.link.pinned == child && scene.node(child)?.isAccessibilitySelected?() == true }
        try #require(scene.node(lead, ".fold")?.accessibilityPerformPress?() == true)
        try await a923Until("the collapsed child clock vanishes") { scene.node(child) == nil && scene.elapsed(child) == nil }
        #expect(scene.elapsed(lead) != nil && scene.link.pinned == child)
        try #require(scene.node(lead, ".fold")?.accessibilityPerformPress?() == true)
        try await a923Until("the same selected child returns with its current turn") {
            scene.node(child)?.isAccessibilitySelected?() == true
                && scene.elapsed(child) == "Turn started 2m 5s ago · Includes waits"
        }
        let view = scene.board.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4017-tree.png")
    }
}

@MainActor @Test func a4017_missingTimeApprovalMoveAndDisconnectionRemoveOnlyCurrentReadings() async throws {
    try await withTree17 { scene in
        let id = "rec-box", lead = scene.clock.lead, child = scene.clock.helper
        let host = try #require(scene.app.hosts[id])
        let row = try #require(host.work.chats.firstIndex(where: { $0.chatID == lead }))
        scene.app.hosts[id]?.verifiedClockOffset = nil
        scene.draw(60)
        try await a923Until("missing host clock") { scene.elapsed(lead) == nil && scene.elapsed(child) == nil }
        #expect(scene.node(lead, ".activity") != nil)
        var legacy = host
        legacy.work.chats[row].clearTurnStartedMs()
        scene.app.hosts[id] = legacy
        scene.draw(120)
        try await a923Until("the older chat keeps only activity") { scene.elapsed(lead) == nil && scene.elapsed(child) != nil }
        var pending = host
        pending.work.chats[row].pendingApprovals = 1
        scene.app.hosts[id] = pending
        scene.draw(180)
        #expect(scene.elapsed(lead) == nil)
        var changed = host
        changed.work.chats[row].turnStartedMs = scene.clock.stamp - 10_000
        scene.app.hosts[id] = changed
        scene.draw(240)
        try await a923Until("replacement turn") { scene.elapsed(lead) == "Turn started 5m 10s ago · Includes waits" }
        scene.app.hosts[id]?.work.workspaces[0].moveID = BastionID.make()
        scene.draw(300)
        try await a923Until("moving workspace") { scene.elapsed(lead) == nil && scene.elapsed(child) == nil }
        var unknown = host
        unknown.work.chats[row].activeMs = 0
        scene.app.hosts[id] = unknown
        scene.draw(360)
        try await a923Until("absent activity stays absent") {
            scene.node(lead) != nil && scene.elapsed(lead) == nil && scene.node(lead, ".activity") == nil
        }
        scene.app.hosts[id] = host
        scene.draw(420)
        try await a923Until("valid chat is visible again") { scene.elapsed(lead) != nil }
        scene.app.hosts[id]?.connectionState = .disconnected
        scene.draw(480)
        try await a923Until("disconnected Mac") { scene.elapsed(lead) == nil && scene.elapsed(child) == nil }
        scene.app.hosts[id] = host
    }
}
