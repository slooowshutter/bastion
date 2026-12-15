import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3652Entry(_ index: Int, status: BNToolStatus = .completed, hidden: Bool = false) -> ChatEntry {
    let item = BNItem.with {
        $0.itemID = "step-\(index)"
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.title = "Routes.swift"
        $0.status = status
        $0.inputJson = #"{"file_path":"Routes.swift"}"#
        $0.output = "Result \(index)"
        $0.redacted = hidden
    }
    return ChatEntry(id: item.itemID, turnID: "turn", tsMs: a959NowMs + UInt64(index), body: .item(item))
}

@MainActor private final class A3652Scene {
    let dock: FixtureDock
    let model: DashboardModel
    let link: AgentsLink
    let agent: DashboardAgent
    var state = ChatState()

    init() throws {
        let fixture = try FixtureDock.chat()
        dock = fixture
        model = DashboardModel(style: fixture.style, defaults: MemoryDefaults())
        model.page = .agents
        let shown = try #require(fixture.chat.shown)
        let record = try #require(fixture.chat.record(of: shown))
        let lead = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                                  name: "Route planner", model: record.model, task: "Find a route", status: .running)
        agent = lead
        link = AgentsLink(chat: fixture.chat)
        state.chat = record
        state.chat.state = .running
        state.entries = (0...7).map { a3652Entry($0) }
        fixture.chat.sampleState = { [weak self] id in id == lead.id ? self?.state : nil }
        model.read = { DashboardState(leads: [lead]) }
        model.refresh()
        link.pin(lead.id)
        link.appeared()
    }

    var detail: AgentsDetail { link.detail(of: agent, timeZone: model.timeZone, locale: model.locale) }

    func selection() throws -> AgentsStepChoice {
        let source = try #require(link.toolSource(agent))
        let first = try #require(detail.steps.first)
        return try #require(AgentsStepChoice(step: first, source: source, visit: link.accessVisit))
    }
}

@MainActor @Test func a3652_exactRecentStepTracksFreshResultsAndFailsClosedOnChangedOrAmbiguousIdentity() throws {
    let scene = try A3652Scene()
    let choice = try scene.selection()
    let detail = scene.detail
    @MainActor func current() -> AgentsToolCall? { choice.current(detail, model: scene.model, link: scene.link) }
    #expect(current()?.output == "Result 2")
    scene.state.entries[2] = a3652Entry(2, status: .running)
    #expect(current()?.output == "Waiting for the result…")
    scene.state.entries[2] = a3652Entry(2, status: .failed)
    #expect(current()?.resultTitle == "Error")
    scene.state.entries[2].turnID = "later"
    #expect(current() == nil)
    scene.state.entries[2] = a3652Entry(2)
    scene.state.entries[2].tsMs += 1
    #expect(current() == nil)
    scene.state.entries[2] = a3652Entry(2)
    guard case .item(var changed) = scene.state.entries[2].body else { Issue.record("Missing tool"); return }
    changed.toolKind = .edit
    scene.state.entries[2].body = .item(changed)
    #expect(current() == nil)
    scene.state.entries[2] = a3652Entry(2, hidden: true)
    #expect(current() == nil)
    scene.state.entries[2] = a3652Entry(2)
    scene.state.entries.append(a3652Entry(2))
    #expect(current() == nil)
    scene.state.entries.removeLast()
    scene.state.entries[2].id = "mismatch"
    #expect(current() == nil)
    scene.state.entries[2] = a3652Entry(2)
    scene.state.entries.append(a3652Entry(8))
    #expect(current() == nil)
    scene.state.entries.removeLast()
    scene.state.approvals = [ChatApproval(itemID: "ask", request: a959Request("ask"))]
    #expect(current() == nil)
    scene.state.approvals = []
    try #require(current() != nil)
    scene.link.disappeared()
    #expect(current() == nil)
    scene.link.appeared()
    #expect(current() == nil)
}

@MainActor @Test func a3652_maskingAndSourceChecksAreSharedWithTheToolInspector() throws {
    let scene = try A3652Scene()
    let choice = try scene.selection()
    let detail = scene.detail
    guard case .item(var item) = scene.state.entries[2].body else { Issue.record("Missing tool"); return }
    item.output = "Read .env in this folder"
    item.inputCut = true
    scene.state.entries[2].body = .item(item)
    let hidden = try #require(choice.current(detail, model: scene.model, link: scene.link))
    #expect(hidden.output == "Sensitive content hidden." && hidden.input.contains("cut"))
    scene.state.chat.nativeSessionID += "-replaced"
    #expect(choice.current(detail, model: scene.model, link: scene.link) == nil)
    scene.state.chat.nativeSessionID.removeLast("-replaced".count)
    scene.link.focus(.init(hostID: scene.agent.hostID, projectID: "another"))
    #expect(choice.current(detail, model: scene.model, link: scene.link) == nil)
}

@MainActor private func a3652Node(_ root: NSView, _ suffix: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var queue: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let item = queue.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if item.accessibilityIdentifier?() == "dashboard.agents." + suffix { return item }
        queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3652_recentRowsOpenTheirOwnCallsAndCloseOnBackOrInvalidation() async throws {
    let scene = try A3652Scene()
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for width in [340, 548] {
        let view = AgentsMonitor(model: scene.model, link: scene.link, detail: scene.detail)
        let root = NSHostingView(rootView: view.padding().background(scene.model.look.well))
        let owner = host(root, size: NSSize(width: width, height: 640))
        defer { owner.close() }
        @MainActor func words(_ id: String) -> String? {
            guard let node = a3652Node(root, id) else { return nil }
            let value: (() -> Any?)? = node.accessibilityValue
            return value?() as? String ?? node.accessibilityLabel?()
        }
        try await a923Until("the six recent calls") { words("steps.count") == "Showing 6 of 8 loaded calls" }
        try #require(a3652Node(root, "step.0")?.accessibilityPerformPress?() == true)
        try await a923Until("the first shown step, not the newest") { words("step.output") == "Result 2" }
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3652-\(width).png")
        try #require(a3652Node(root, "step.back")?.accessibilityPerformPress?() == true)
        try await a923Until("the recent rows return") { a3652Node(root, "step.1") != nil && words("step.output") == nil }
        try #require(a3652Node(root, "step.1")?.accessibilityPerformPress?() == true)
        try await a923Until("the next step of the same kind") { words("step.output") == "Result 3" }
        scene.state.approvals = [ChatApproval(itemID: "ask", request: a959Request("ask"))]
        scene.link.objectWillChange.send()
        try await a923Until("a request takes priority over the step") { words("step.output") == nil }
        scene.state.approvals = []
        scene.link.objectWillChange.send()
        try await a923Until("the inspector stays closed until selected again") {
            a3652Node(root, "step.1") != nil && words("step.output") == nil
        }
        try #require(a3652Node(root, "step.0")?.accessibilityPerformPress?() == true)
        try await a923Until("an explicit choice after the request") { words("step.output") == "Result 2" }
        scene.link.pin(scene.agent.id)
        try await a923Until("another visit retires the old selection") { words("step.output") == nil }
    }
}
