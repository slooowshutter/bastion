import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4151Mac: Sendable {
    // At 00:02 UTC both agents predate midnight, but both recorded turns fall today.
    let end: UInt64 = 1_799_971_320_000
    let workspace = BastionID.make()
    let lead = BastionID.make()
    let child = BastionID.make()
    let other = BastionID.make()
    let queries = Shared<[BNUsageQuery]>([])
    let missing = Shared(false)
    let cut = Shared(false)

    var snapshot: BNHostSnapshot {
        let project = BastionID.make(), org = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = org; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = org; $0.kind = .git
                $0.name = "Field notes"; $0.createdMs = end - 500_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.state = .ready
                $0.name = "Birds"; $0.createdMs = end - 450_000
            }]
            state.chats = [lead, child, other].map { id in
                .with {
                    $0.chatID = id; $0.workspaceID = workspace; $0.agent = "codex"
                    $0.title = id == child ? "Check sightings" : "Arrange photos"
                    $0.parentChatID = id == child ? lead : ""
                    $0.createdMs = end - (id == child ? 360_000 : 380_000)
                    $0.activeMs = end - 1_000; $0.lastSeq = 9
                    $0.state = .running; $0.turnStartedMs = end - 30_000
                }
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .usageQuery(let query) = command.body else { return nil }
        guard query.groupBy.contains(.turnStatus) else { return .usageReport(.init()) }
        queries.change { $0.append(query) }
        return .usageReport(.with { report in
            report.cut = cut.value
            report.rows = [lead, child].map { id in
                let absent = id == child && missing.value
                return BNUsageRow.with {
                    $0.chatID = id; $0.turnID = "earlier"; $0.turns = 1
                    $0.keys = [workspace, id + "/earlier", "completed", absent ? "missing" : "reported", "reported"]
                    $0.tsMs = end - 60_000
                    $0.durationMs = 10_000
                    $0.costReportedUsd = absent ? 0 : (id == lead ? 0.25 : 0.50)
                }
            }
        })
    }
}

@MainActor private struct A4151Scene {
    let source: A4151Mac
    let app: AppModel
    let board: DashboardController
    var model: DashboardModel { board.model }
    var link: AgentsLink { AgentsLink.of(model) }
    var button: AnyObject? { node("dashboard.agents.branch.read") }

    func node(_ id: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func text(_ id: String) -> String {
        guard let node = node(id) else { return "" }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?() ?? ""
    }

    func check() async throws {
        try await a923Until("ready to read the selected branch") { button?.isAccessibilityEnabled?() == true }
        try #require(button?.accessibilityPerformPress?() == true)
    }
}

@MainActor private func a4151Tree(_ test: @MainActor (A4151Scene) async throws -> Void) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    let source = A4151Mac()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the in-memory Mac's three chats") { app.work.hosts().first?.work.chats.count == 3 }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let scene = A4151Scene(source: source, app: app, board: board)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { Date(timeIntervalSince1970: Double(source.end) / 1000) }
        model.timeZone = .gmt
        app.hosts["rec-box"]?.clockOffset = 0
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1700))
        dock.controller.openDashboard(page: .agents, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let lead = try #require(AgentsData.agent(source.lead, in: model.state))
        try #require(scene.link.pin(lead, in: model.state))
        try await a923Until("the selected branch without a read") {
            scene.button != nil && scene.node(AgentsID.card(source.child)) != nil
        }
        #expect(source.queries.value.isEmpty && model.branchUsage == nil)
        try await test(scene)
        #expect(dock.controller.window?.isVisible != true)
    }
}

@MainActor @Test func a4151_singleExplicitReadShowsTheSelectedBranchAndHonestMissingPrices() async throws {
    try await a4151Tree { scene in
        let host = scene.source
        let parent = AgentsID.card(host.lead), child = AgentsID.card(host.child)
        let own = "dashboard.agents.branch.self", total = "dashboard.agents.branch.total"
        #expect(scene.node(parent + ".usage") == nil && scene.node(child + ".usage") == nil)
        let watches = scene.app.chat.followedChats
        try await scene.check()
        try await a923Until("separate own and whole branch amounts") {
            scene.text(own).contains("$0.25") && scene.text(total).contains("$0.75")
                && scene.text(parent + ".usage").contains("$0.75") && scene.text(child + ".usage").contains("$0.50")
        }
        let query = try #require(host.queries.value.first)
        #expect(host.queries.value.count == 1)
        #expect(query.filter.map(\.values) == [[host.workspace], [host.lead, host.child]])
        #expect(query.fromMs == DashboardUsage.startOfDay(scene.model.clock(), timeZone: .gmt) && query.toMs == host.end)
        #expect(scene.text(total).contains("2 reported turns today") && scene.text(total).contains("Agent time"))
        #expect(scene.node(AgentsID.card(host.other) + ".usage") == nil)
        #expect(scene.node(parent + ".fold") != nil && scene.node(child + ".elapsed") != nil)
        #expect(scene.app.chat.followedChats == watches)
        host.missing.value = true
        try await scene.check()
        try await a923Until("missing cost propagates to the whole branch") {
            scene.text(total).contains("Cost not reported") && scene.text(child + ".usage").contains("Cost not reported")
        }
        #expect(scene.text(own).contains("$0.25") && !scene.text(parent + ".usage").contains("$"))
        host.cut.value = true
        try await scene.check()
        try await a923Until("a cut report cannot leave a partial amount") {
            scene.node("dashboard.agents.branch.failure") != nil && scene.node(parent + ".usage") == nil
        }
        #expect(scene.node(total) == nil && host.queries.value.count == 3)
    }
}

@MainActor @Test func a4151_anotherTurnDeviceOrDayCannotReuseAnyCardInTheReport() async throws {
    try await a4151Tree { scene in
        let model = scene.model
        let id = "rec-box"
        let original = try #require(scene.app.hosts[id])
        let child = try #require(original.work.chats.firstIndex { $0.chatID == scene.source.child })
        let card = AgentsID.card(scene.source.child) + ".usage"
        try await scene.check()
        try await a923Until("the observed helper") { scene.node(card) != nil }
        let read = try #require(model.branchUsage)
        for change: (inout AppModel.Host) -> Void in [
            { $0.welcomeHostID = "replacement" }, { $0.connectionState = .disconnected }, { $0.state.epoch = 2 },
            { $0.work.workspaces[0].createdMs += 1 }, { $0.work.projects[0].createdMs += 1 },
            { $0.work.chats[child].nativeSessionID = "replacement" }, { $0.work.chats[child].turnStartedMs += 1 },
            { $0.work.chats[child].createdMs += 1 }, { $0.work.chats[child].lastSeq += 1 },
            { $0.work.chats[child].parentChatID = "" },
        ] {
            var changed = original
            change(&changed)
            scene.app.hosts[id] = changed
            #expect(!read.matches(in: model, link: scene.link))
            scene.app.hosts[id] = original
        }
        scene.app.hosts[id]?.work.chats[child].lastSeq += 1
        model.refresh()
        try await a923Until("a later turn clears the entire report") { scene.node(card) == nil && model.branchUsage == nil }
        #expect(scene.source.queries.value.count == 1)
        try await scene.check()
        try await a923Until("a refreshed report") { scene.node(card) != nil }
        let tomorrow = model.clock().addingTimeInterval(86_400)
        model.clock = { tomorrow }
        model.refresh()
        try await a923Until("midnight clears usage") { model.branchUsage == nil && scene.node(card) == nil }
        #expect(scene.source.queries.value.count == 2)
    }
}

@MainActor @Test func a4151_returningToTheSameAgentOrUncoveringItRequiresAnotherClick() async throws {
    try await a4151Tree { scene in
        let model = scene.model
        let parent = try #require(AgentsData.agent(scene.source.lead, in: model.state))
        let child = try #require(AgentsData.agent(scene.source.child, in: model.state))
        let card = AgentsID.card(parent.id) + ".usage"
        try await scene.check()
        try await a923Until("a loaded branch") { scene.node(card) != nil }
        let previous = try #require(model.branchUsage)
        try #require(scene.link.pin(child, in: model.state))
        try #require(scene.link.pin(parent, in: model.state))
        #expect(!previous.matches(in: model, link: scene.link))
        try await a923Until("no report on the next visit") { scene.node(card) == nil && scene.button != nil }
        #expect(scene.source.queries.value.count == 1)
        try await scene.check()
        try await a923Until("second explicit read") { scene.node(card) != nil }
        let content = try #require(scene.board.view.window?.contentView)
        let cover = try #require(scene.link.accessCover)
        let overlay = NSView(frame: content.bounds)
        content.addSubview(overlay)
        defer { overlay.removeFromSuperview() }
        cover.look()
        try await a923Until("the covered view hides all usage") { scene.button == nil && scene.node(card) == nil }
        overlay.removeFromSuperview()
        cover.look()
        try await a923Until("the restored view has no amounts") { scene.button != nil && scene.node(card) == nil }
        #expect(scene.source.queries.value.count == 2)
    }
}
