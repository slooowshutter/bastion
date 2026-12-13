import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3564Entry(_ id: String, kind: BNToolKind, status: BNToolStatus) -> ChatEntry {
    let item = BNItem.with {
        $0.kind = .toolCall; $0.itemID = id; $0.toolKind = kind; $0.status = status
        $0.name = kind == .execute ? "Bash" : "Read"
        $0.inputJson = #"{"command":"private-command"}"#
        $0.output = "private-output\n"
        $0.title = "private-title"
    }
    return ChatEntry(id: id, turnID: "t1", tsMs: a959NowMs, body: .item(item))
}

@MainActor private func a3564Hosts(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    let hosts = a959Hosts(chips, box)
    let steps = [a3564Entry("read", kind: .read, status: .completed), a3564Entry("test", kind: .execute, status: .failed)]
    for id in ["c-ask", "c-fail", "c-move"] {
        box.states[id]?.entries.insert(contentsOf: steps, at: 0)
        box.states[id]?.lastSeq = 10
    }
    box.states["c-ask"]?.entries.append(a3564Entry("tool-req-a", kind: .execute, status: .awaitingApproval))
    box.states["c-move"]?.entries.append(a3564Entry("tool-req-m", kind: .execute, status: .awaitingApproval))
    return hosts
}

@MainActor @Test func a3564_onlyTheExactHeldChatCanSummarizeItsTurn() throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a3564Hosts)
    let model = dashboard.model
    let ask = try a959Item(dashboard, "c-ask")
    let failed = try a959Item(dashboard, "c-fail")
    #expect(ask.before?.calls.map(\.name) == ["Read", "Bash"])
    #expect(failed.before?.calls.map(\.status) == [.done, .failed])
    #expect(try a959Item(dashboard, "c-wait").before == nil)
    #expect(try a959Item(dashboard, "c-move").before == nil)
    let original = try #require(box.states["c-ask"])
    box.states["c-ask"]?.chat.workspaceID = "elsewhere"
    model.refresh()
    #expect(try a959Item(dashboard, "c-ask").before == nil)
    box.states["c-ask"] = original
    window.chat.isReady = { _ in false }
    model.refresh()
    #expect(try a959Item(dashboard, "c-ask").before == nil)
    window.chat.isReady = { _ in true }
    let hosts = window.work.hosts()
    var other = hosts
    other[1].work.chats.append(original.chat)
    window.work.hosts = { [other] in other }
    window.chat.hosts = window.work.hosts
    model.refresh()
    #expect(try a959Item(dashboard, "c-ask").before == nil)
}

@MainActor @Test func a3564_aChangedCardOrEitherProjectFilterBlocksTheJumpWithoutClearingTheFilter() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a3564Hosts)
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let item = try await a959Front(window, dashboard, box, "c-ask")
    let project = try #require(item.agent.project?.id)
    let other = try #require(try a959Item(dashboard, "c-fail").agent.project?.id)
    try #require(other != project)
    link.focus(other)
    model.showNeedsYouRun(item)
    #expect(model.page == .needsYou && link.projectID == other)
    link.focus(project)
    model.needsYou.projectID = other
    model.showNeedsYouRun(item)
    #expect(model.page == .needsYou && model.needsYou.projectID == other)
    model.needsYou.projectID = project
    box.states["c-ask"]?.lastSeq += 1
    model.showNeedsYouRun(item)
    #expect(model.page == .needsYou && link.pinned == nil)
    model.refresh()
    let updated = try a959Item(dashboard, "c-ask")
    model.needsYou.windowHidden = true
    model.showNeedsYouRun(updated)
    #expect(model.page == .needsYou)
    model.needsYou.windowHidden = false
    a959Resolve(box, "c-ask")
    model.showNeedsYouRun(updated)
    #expect(model.page == .needsYou && link.pinned == nil)
}

@MainActor private func a3564Labels(_ root: NSView) -> [String: AnyObject] {
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    var nodes: [String: AnyObject] = [:]
    while let node = pending.popLast() {
        let value: (() -> Any?)? = node.accessibilityValue
        if let label = node.accessibilityLabel?() { nodes[label] = node }
        if let text = value?() as? String { nodes[text] = node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nodes
}

@MainActor @Test func a3564_approvalAndFailurePreviewsAreAccessibleAndTheirJumpNeverAnswers() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    for wide in [false, true] {
        let box = A959States()
        let (window, dashboard) = try a959Window(box, hosts: a3564Hosts)
        let model = dashboard.model
        model.needsYou.send = { _, _, done in Issue.record("Unexpected command"); done(nil) }
        if wide {
            let group = try #require(window.view.model.group(holding: DashboardController.panelID)).id
            window.view.change { $0.maximize(group) }
            try await a35Until("the split Needs you page") {
                window.root.layoutSubtreeIfNeeded()
                return dashboard.view.bounds.width >= NeedsYouMetrics.splitFrom
            }
        }
        let item = try await a959Front(window, dashboard, box, wide ? "c-fail" : "c-ask")
        let title = wide ? "Before it stopped" : "Before it asked"
        try await a35Until("the step preview for \(title)") { a3564Labels(dashboard.view)[title] != nil }
        let nodes = a3564Labels(dashboard.view)
        #expect(nodes["Bash, failed, 1 line of output"] != nil && nodes["Read, done, 1 line of output"] != nil)
        #expect(!nodes.keys.contains { $0.contains("private-") })
        let card = try #require(item.frontKey)
        #expect(model.needsYouArmed(card))
        model.restartNeedsYouDelays()
        #expect(!model.needsYouArmed(card))
        let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size, scale: 1)
        Attachment.record(png, named: wide ? "a3564-wide.png" : "a3564-narrow.png")
        let jump = try #require(nodes["See its whole run"])
        try #require(jump.accessibilityPerformPress?() == true)
        try await a35Until("Agents for this exact chat") { model.page == .agents }
        let link = AgentsLink.of(model)
        let front = try #require(link.front(in: link.visible(in: model.state)))
        #expect(AgentsLink.shown(front) == AgentsLink.shown(item.agent))
        model.showNeedsYouRun(item)
        #expect(link.pinned == item.agent.id && model.needsYou.answers.isEmpty)
    }
}
