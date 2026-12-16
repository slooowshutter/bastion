import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4485_reorderingChangesOnlyTheDisplayedListAndItsKeyboardOrder() async throws {
    let dock = try FixtureDock.chat()
    let shown = try #require(dock.chat.shown)
    let record = try #require(dock.chat.record(of: shown))
    let agent = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                               name: "Reader", model: record.model, task: "Check routes", status: .running)
    var state = ChatState()
    for (index, id) in ["first", "middle", "last"].enumerated() {
        for status in [BNToolStatus.running, .completed] {
            var event = BNAgentEvent()
            event.seq = state.lastSeq + 1
            event.turnID = "turn"
            event.itemID = id
            event.tsMs = a959NowMs + UInt64(index) * 500 + (status == .running ? 0 : 200)
            event.itemCompleted.item = .with {
                $0.itemID = id
                $0.kind = .toolCall
                $0.toolKind = .read
                $0.title = "Routes.swift"
                $0.inputJson = #"{"file_path":"Routes.swift"}"#
                $0.status = status
                $0.output = status == .completed ? "Result \(id)" : ""
            }
            ChatStore.apply(&state, event)
        }
    }
    state.chat = record
    state.chat.state = .running
    let box = A959States()
    box.states[agent.id] = state
    dock.chat.sampleState = { box.states[$0] }
    let model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
    model.page = .agents
    model.layout = { .notion }
    model.read = { DashboardState(leads: [agent]) }
    model.refresh()
    let link = AgentsLink(chat: dock.chat)
    link.pin(agent.id)
    link.appeared()
    defer { link.disappeared() }
    let detail = link.detail(of: agent, timeZone: model.timeZone, locale: model.locale)
    try #require(detail.steps.map(\.id) == ["first", "middle", "last"])
    let root = NSHostingView(rootView: AgentsMonitor(model: model, link: link, detail: detail).padding())
    let window = host(root, size: NSSize(width: 340, height: 640))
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
    @MainActor func above(_ first: Int, _ second: Int) -> Bool {
        guard let a = node("step.\(first)")?.accessibilityFrame?(),
              let b = node("step.\(second)")?.accessibilityFrame?() else { return false }
        return a.midY > b.midY
    }
    @MainActor func focus(_ index: Int) -> Bool {
        node("step.\(index)")?.isAccessibilityFocused?() == true
    }
    @MainActor func move(_ key: NSEvent.SpecialKey, code: UInt16, to index: Int) async throws {
        let scalar = try #require(UnicodeScalar(key.rawValue))
        window.sendEvent(try #require(keyEvent(String(scalar), .function, code: code)))
        try await a923Until("keyboard moved to source step \(index)") { focus(index) }
    }
    let control = "steps.newestFirst"
    try await a923Until("all steps initially appear oldest first") {
        node(control)?.accessibilityLabel?() == "Newest first" && above(0, 1) && above(1, 2)
    }
    try #require(node(control)?.accessibilityPerformPress?() == true)
    try await a923Until("the latest is at the top with its own output") {
        above(2, 1) && above(1, 0) && node("step.2")?.accessibilityLabel?()?.contains("Result last") == true
    }
    #expect(node("step.0")?.accessibilityLabel?()?.contains("Result first") == true)
    try #require(node("step.2")?.accessibilityPerformPress?() == true)
    try await a923Until("the top step keeps its chronological measurement and inspector") {
        node("step.back")?.isAccessibilityFocused?() == true &&
            node("step.timing")?.accessibilityLabel?() == "Measured step 3 of 3"
    }
    let output = try #require(node("step.output"))
    let value: (() -> Any?)? = output.accessibilityValue
    #expect((value?() as? String ?? output.accessibilityLabel?()) == "Result last")
    window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
    try await a923Until("Escape restores focus to the same top step") { focus(2) && above(2, 1) }
    try await move(.downArrow, code: 125, to: 1)
    try await move(.upArrow, code: 126, to: 2)
    try await move(.end, code: 119, to: 0)
    try await move(.home, code: 115, to: 2)
    try #require(node(control)?.accessibilityPerformPress?() == true)
    try await a923Until("reordering preserves focus on the same call") { above(0, 2) && focus(2) }
    try await move(.home, code: 115, to: 0)
    try await move(.end, code: 119, to: 2)
    try #require(node(control)?.accessibilityPerformPress?() == true)
    try await a923Until("newest first again") { above(2, 0) }
    try #require(node("step.1")?.accessibilityPerformPress?() == true)
    try await a923Until("the middle step opens") { node("step.output") != nil }
    box.states[agent.id]?.approvals = [ChatApproval(itemID: "ask", request: a959Request("ask"))]
    link.objectWillChange.send()
    try await a923Until("an approval removes inspection and ordering controls") {
        node("step.output") == nil && node(control) == nil
    }
    box.states[agent.id] = state
    link.objectWillChange.send()
    try await a923Until("the same visit keeps its order with the inspector closed") {
        node(control) != nil && above(2, 0) && node("step.output") == nil
    }
    link.pin(agent.id)
    try await a923Until("a fresh visit resets the order") { node(control) != nil && above(0, 1) && above(1, 2) }
    #expect(!window.isVisible)
}
