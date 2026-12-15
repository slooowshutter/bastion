import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4162Overview(
    _ layout: PageLayout,
    _ body: @MainActor (AppModel, DashboardModel, NeedsYouItem, Shared<[BNCheckedChatAction]>) async throws -> Void
) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    let calls = Shared<[BNCheckedChatAction]>([])
    try await withFixApp(answer: { request in
        guard case .checkedChatAction(let check) = request.body else { return nil }
        calls.change { $0.append(check) }
        return .done(.init())
    }) { app, dock in
        try await a35Until("the host's first snapshot") { app.hosts["rec-box"]?.state.epoch != nil }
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
        model.layout = { layout }
        model.registeredApp = { [weak app] in app }
        dock.controller.window?.setContentSize(NSSize(width: 1450, height: 1470))
        dock.controller.home.show(page: .overview)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let item = try #require(model.needsYouItems.first)
        try #require(item.agent.lastTurn?.eligibleFailure == record)
        try await body(app, model, item, calls)
        #expect(dock.controller.window?.isVisible != true)
    }
}

@MainActor private func a4162Control(_ model: DashboardModel, _ id: String) -> AnyObject? {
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

@MainActor @Test func a4162_onlyTheFreshVisibleClassicRowCanAcknowledgeOneFailure() async throws {
    try await a4162Overview(.classic) { app, model, item, calls in
        let agent = item.agent
        let id = "dashboard.agents.setAside"
        try await a923Until("the Classic inbox action") { a4162Control(model, id)?.isAccessibilityEnabled?() == true }
        let original = try #require(AgentsSetAsideTarget(agent, in: model))
        let generation = try #require(await original.failure.machine.connection.chatActionGeneration)
        model.filter = .running
        #expect(AgentsSetAsideTarget(agent, in: model) == nil)
        model.filter = .failed
        #expect(!model.setAsideFailure(agent, observed: original, generation: generation))
        let current = try #require(AgentsSetAsideTarget(agent, in: model))
        let source = try #require(app.hosts["rec-box"]?.work)
        app.hosts["rec-box"]?.work.chats[0].lastTurn.seq += 1
        #expect(!current.current(agent, in: model))
        app.hosts["rec-box"]?.work = source
        let view = try #require(model.owner?.dashboard?.view.window?.contentView)
        let cover = NSView(frame: view.bounds)
        view.addSubview(cover)
        #expect(!model.setAsideFailure(agent, observed: current, generation: generation))
        cover.removeFromSuperview()
        try await a923Until("the newly visible action") { a4162Control(model, id)?.isAccessibilityEnabled?() == true }
        try #require(calls.value.isEmpty)
        try #require(a4162Control(model, id)?.accessibilityPerformPress?() == true)
        try await a923Until("single acknowledgement") { calls.value.count == 1 }
        #expect(calls.value.first?.setFailureAside == true)
        #expect(!model.setAsideFailure(agent, observed: current, generation: generation))
        #expect(model.inbox == [agent] && model.needsYou.later.isEmpty)
    }
}

@MainActor @Test func a4162_laterAndReviewInNotionSendNothing() async throws {
    try await a4162Overview(.notion) { _, model, item, calls in
        let later = HomeOverviewID.button("\(item.id).setAside")
        let review = HomeOverviewID.button("\(item.id).reviewFailure")
        try await a923Until("local Later and Review failure") {
            a4162Control(model, later) != nil && a4162Control(model, review) != nil
        }
        #expect(a4162Control(model, "dashboard.agents.setAside") == nil)
        try #require(a4162Control(model, later)?.accessibilityPerformPress?() == true)
        try await a923Until("only moved to the end of the list") { model.needsYou.later.contains(item.id) }
        #expect(model.page == .overview && calls.value.isEmpty)
        try #require(a4162Control(model, review)?.accessibilityPerformPress?() == true)
        try await a923Until("review the same failure") { model.page == .needsYou && model.needsYou.picked == item.id }
        #expect(calls.value.isEmpty && model.needsYouFront == item)
    }
}
