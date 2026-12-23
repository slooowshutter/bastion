import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class A4540Monitor {
    let dock: FixtureDock
    let model: DashboardModel
    let link: AgentsLink
    var agent: DashboardAgent
    var state = ChatState()

    init(_ layout: PageLayout = .classic) throws {
        let dock = try FixtureDock.chat()
        self.dock = dock
        let shown = try #require(dock.chat.shown)
        let record = try #require(dock.chat.record(of: shown))
        agent = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                               name: "Routes", model: record.model, task: "Check routes", status: .running)
        model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
        link = AgentsLink(chat: dock.chat)
        state.chat = record
        state.chat.state = .running
        state.chat.pendingApprovals = 0
        dock.chat.sampleState = { [weak self] id in id == shown.chatID ? self?.state : nil }
        model.page = .agents
        model.layout = { layout }
        model.read = { [weak self] in DashboardState(leads: self.map { [$0.agent] } ?? []) }
        model.refresh()
        link.pin(shown.chatID)
        link.appeared()
    }

    func add(_ kind: BNToolKind, status: BNToolStatus = .completed) {
        let id = "call-\(state.entries.count)"
        let item = BNItem.with {
            $0.itemID = id
            $0.kind = .toolCall
            $0.toolKind = kind
            $0.name = "mcp__private__custom"
            $0.title = "Private.swift"
            $0.inputJson = #"{"file_path":"Private.swift"}"#
            $0.output = "Private result"
            $0.status = status
        }
        state.entries.append(ChatEntry(id: id, turnID: "trip", tsMs: a959NowMs + UInt64(state.entries.count), body: .item(item)))
    }

    var detail: AgentsDetail { link.detail(of: agent, timeZone: model.timeZone, locale: model.locale) }
    var fold: AgentsMonitorFold? { AgentsMonitorFold(detail, model: model, link: link) }
    var kinds: [AgentsToolKind] { AgentsStepChoice.foldedKinds(detail, model: model, link: link) }
}

@MainActor @Test func a4540_lastOccurrenceOfEachKnownToolIsBoundedByTheVerifiedRecentRows() throws {
    let scene = try A4540Monitor()
    defer { scene.link.disappeared() }
    try #require(scene.fold != nil)
    #expect(scene.kinds.isEmpty)
    for kind in [BNToolKind.fetch, .read, .edit, .search, .execute, .read] { scene.add(kind) }
    #expect(scene.kinds == [.edit, .search, .terminal, .read])
    #expect(scene.kinds.count == Limits.monitorToolsShown)
    scene.add(.mcp)
    scene.add(.other)
    scene.add(.agent, status: .pending)
    #expect(scene.kinds == [.search, .terminal, .read])
    let detail = scene.detail
    let selection = try #require(scene.fold)
    let duplicate = try #require(scene.state.entries.first { $0.id == "call-5" })
    scene.state.entries.append(duplicate)
    #expect(!AgentsStepChoice.foldedKinds(detail, model: scene.model, link: scene.link).contains(.read))
    scene.state.chat.nativeSessionID += "-replacement"
    #expect(scene.fold == nil)
    #expect(AgentsStepChoice.foldedKinds(detail, model: scene.model, link: scene.link).isEmpty)
    scene.state.chat.nativeSessionID.removeLast("-replacement".count)
    scene.link.pin(scene.agent.id)
    #expect(scene.fold != selection)
    scene.model.page = .overview
    #expect(scene.fold == nil)
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a4540_foldedBarHandsBackKeyboardFocusAndYieldsToAttention(_ layout: PageLayout) async throws {
    let scene = try A4540Monitor(layout)
    defer { scene.link.disappeared() }
    scene.add(.read)
    scene.add(.edit)
    scene.add(.other)
    let link = scene.link
    let model = scene.model
    let size = NSSize(width: layout == .classic ? 340 : DashboardAgentsMetrics.side, height: 540)
    @MainActor func monitor() -> some View {
        AgentsMonitor(model: model, link: link, detail: scene.detail, visible: CGRect(origin: .zero, size: size))
            .padding().coordinateSpace(name: AgentsID.scroll)
    }
    let root = NSHostingView(rootView: monitor())
    let window = host(root, size: size)
    defer { window.close() }
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let old = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: old), with: key) }

    @MainActor func node(_ suffix: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = [ObjectIdentifier: AnyObject]()
        while let item = pending.popLast() {
            guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
            if item.accessibilityIdentifier?() == "dashboard.agents." + suffix { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func collapse() async throws {
        try await a923Until("the verified expanded monitor") { node("monitor.collapse") != nil && node("step.0") != nil }
        try #require(node("monitor.collapse")?.accessibilityPerformPress?() == true)
        try await a923Until("keyboard focus moves to the compact bar") {
            node("monitor.expand")?.isAccessibilityFocused?() == true && node("step.0") == nil
        }
    }
    try await collapse()
    let label = try #require(node("monitor.expand")?.accessibilityLabel?())
    #expect(label.contains("Recent tools Read, Edit"))
    #expect(!label.lowercased().contains("private"))
    #expect(node("monitor.log") != nil)
    try #require(node("monitor.expand")?.accessibilityPerformPress?() == true)
    try await a923Until("focus returns to the expanded monitor") {
        node("monitor.collapse")?.isAccessibilityFocused?() == true && node("step.0") != nil
    }
    try await collapse()
    link.pin(scene.agent.id)
    try await collapse()
    scene.state.approvals = [ChatApproval(itemID: "ask", request: a959Request("ask"))]
    link.objectWillChange.send()
    try await a923Until("approval restores the full monitor and removes the toggle") {
        node("monitor.expand") == nil && node("monitor.collapse") == nil && node("monitor.log") != nil
    }
    root.rootView = monitor()
    try await a923Until("the current approval has both original actions and no fold control") {
        node("monitor.allowOnce") != nil && node("monitor.deny") != nil && node("monitor.collapse") == nil
    }
    scene.state.approvals = []
    root.rootView = monitor()
    link.objectWillChange.send()
    try await collapse()
    scene.agent.status = .failed
    model.refresh()
    root.rootView = monitor()
    try await a923Until("a failure stays visible with no fold control") {
        node("monitor.expand") == nil && node("monitor.collapse") == nil && node("step.0") != nil
    }
    #expect(!window.isVisible)
}
