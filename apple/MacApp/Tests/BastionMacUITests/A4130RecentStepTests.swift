import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4130History(_ record: BNChat) -> ChatState {
    var state = ChatState()
    func event(_ id: String, _ kind: BNToolKind, _ status: BNToolStatus, _ time: UInt64) {
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.turnID = "turn"
        event.itemID = id
        event.tsMs = a959NowMs + time
        event.itemCompleted.item = .with {
            $0.itemID = id
            $0.kind = .toolCall
            $0.toolKind = kind
            $0.title = "Routes.swift"
            $0.status = status
            $0.output = status == .running ? "" : "Result \(id)"
        }
        ChatStore.apply(&state, event)
    }
    event("older", .read, .running, 10)
    event("older", .read, .completed, 50)
    event("first", .read, .running, 100)
    event("first", .read, .completed, 300)
    event("untimed", .read, .completed, 350)
    event("second", .edit, .running, 400)
    event("second", .edit, .failed, 1_000)
    for index in 3..<AgentsData.stepCount {
        event("other-\(index)", .read, .completed, 1_000 + UInt64(index))
    }
    state.chat = record
    state.chat.state = .running
    return state
}

@MainActor @Test func a4130_timelineOpensOnlyMeasuredRecentStepsAcrossToolsAndYieldsToApprovals() async throws {
    let dock = try FixtureDock.chat()
    let shown = try #require(dock.chat.shown)
    let record = try #require(dock.chat.record(of: shown))
    let agent = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                               name: "Routes", model: record.model, task: "Check routes", status: .running)
    let box = A959States()
    let state = a4130History(record)
    box.states[agent.id] = state
    dock.chat.sampleState = { box.states[$0] }
    let model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
    model.page = .agents
    model.read = { DashboardState(leads: [agent]) }
    model.refresh()
    let link = AgentsLink(chat: dock.chat)
    link.pin(agent.id)
    link.appeared()
    defer { link.disappeared() }
    let detail = link.detail(of: agent, timeZone: model.timeZone, locale: model.locale)
    try #require(detail.steps.prefix(3).map(\.id) == ["first", "untimed", "second"])
    let source = try #require(link.toolSource(agent))
    let steps = AgentsSteps(model: model, link: link, detail: detail, choices: detail.steps.map {
        AgentsStepChoice(step: $0, source: source, visit: link.accessVisit)
    })
    let root = NSHostingView(rootView: steps.padding())
    let window = host(root, size: NSSize(width: 340, height: 640))
    defer { window.close() }
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    @MainActor func node(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let child = pending.popLast() {
            guard seen.insert(ObjectIdentifier(child)).inserted else { continue }
            if child.accessibilityIdentifier?() == id { return child }
            pending += ((child.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func output() -> String? {
        guard let item = node("dashboard.agents.step.output") else { return nil }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?()
    }
    @MainActor func strip() -> AnyObject? { node("agent.steps.timeline") }
    @MainActor func timing() -> String? { strip()?.accessibilityValueDescription?() }

    try await a923Until("only the two measured steps in the recent rows") { timing() == "2 measured steps" }
    try #require(strip()?.accessibilityPerformIncrement?() == true)
    try await a923Until("the timed read") { output() == "Result first" }
    let first = try #require(timing())
    #expect(first.contains("1/2") && first.contains("+0 ms") && first.contains("200 ms") && first.contains("25"))
    try #require(strip()?.accessibilityPerformIncrement?() == true)
    try await a923Until("the failed edit in the same inspector") { output() == "Result second" }
    let second = try #require(timing())
    #expect(second.contains("2/2") && second.contains("failed") && second.contains("+300 ms"))
    #expect(second.contains("600 ms") && second.contains("75"))
    try await a923Until("the inspector's Back control has focus") {
        node("dashboard.agents.step.back")?.isAccessibilityFocused?() == true
    }
    window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
    try await a923Until("Escape focuses the selected edit in older-first order") {
        output() == nil && node("dashboard.agents.step.2")?.isAccessibilityFocused?() == true
    }
    try #require(node("dashboard.agents.step.1")?.accessibilityPerformPress?() == true)
    try await a923Until("a call without timing still opens without claiming a share") {
        output() == "Result untimed" && timing() == "2 measured steps"
    }
    try #require(strip()?.accessibilityPerformDecrement?() == true)
    try await a923Until("the latest measured call") { output() == "Result second" }
    let index = try #require(state.entries.firstIndex { $0.id == "second" })
    box.states[agent.id]?.entries[index].turnID = "other"
    link.objectWillChange.send()
    try await a923Until("a different turn invalidates the displayed call") {
        output() == nil && timing()?.hasPrefix("1 measured") == true
    }
    box.states[agent.id] = state
    link.objectWillChange.send()
    try await a923Until("restoring the history leaves the inspector closed") {
        output() == nil && timing() == "2 measured steps"
    }
    try #require(strip()?.accessibilityPerformIncrement?() == true)
    try await a923Until("the first step opens again") { output() == "Result first" }
    box.states[agent.id]?.approvals = [ChatApproval(itemID: "ask", request: a959Request("ask"))]
    link.objectWillChange.send()
    try await a923Until("an approval removes both inspector and timeline") { output() == nil && strip() == nil }
    #expect(link.chat === dock.chat)
    #expect(!window.isVisible)
}
