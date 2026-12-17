import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4462History(_ record: BNChat) -> ChatState {
    var state = ChatState()
    let events: [(String, UInt64, BNToolStatus)] = [
        ("read", 100, .running), ("read", 300, .completed),
        ("missing", 340, .completed),
        ("backward", 370, .running), ("backward", 350, .completed),
        ("edit", 400, .running), ("edit", 1_000, .failed)
    ]
    for (id, time, status) in events {
        var event = BNAgentEvent()
        event.seq = state.lastSeq + 1
        event.turnID = "turn"
        event.itemID = id
        event.tsMs = a959NowMs + time
        event.itemCompleted.item = .with {
            $0.itemID = id
            $0.kind = .toolCall
            $0.toolKind = id == "edit" ? .edit : .read
            $0.title = "Routes.swift"
            $0.status = status
            $0.output = status == .running ? "" : "Result \(id)"
        }
        ChatStore.apply(&state, event)
    }
    state.chat = record
    state.chat.state = .running
    return state
}

@MainActor @Test func a4462_selectedStepDescribesOnlyVerifiedTimingAndClearsOnReplacement() async throws {
    let dock = try FixtureDock.chat()
    let shown = try #require(dock.chat.shown)
    let record = try #require(dock.chat.record(of: shown))
    let agent = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                               name: "Reader", model: record.model, task: "Check routes", status: .running)
    let box = A959States()
    box.states[agent.id] = a4462History(record)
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
    try #require(detail.steps.map(\.id) == ["read", "missing", "backward", "edit"])
    let view = AgentsMonitor(model: model, link: link, detail: detail)
    let root = NSHostingView(rootView: view.padding().background(model.look.well))
    let window = host(root, size: NSSize(width: 340, height: 640))
    defer { window.close() }
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: key) }

    @MainActor func node(_ suffix: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "dashboard.agents.step." + suffix { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func open(_ index: Int) async throws {
        let suffix = String(index)
        try await a923Until("the step list is ready") { node(suffix) != nil && node("timing") == nil }
        try #require(node(suffix)?.accessibilityPerformPress?() == true)
        try await a923Until("the selected step opens") { node("output") != nil }
    }
    try await open(0)
    try await a923Until("the first measured step has a readable position") {
        node("timing")?.accessibilityLabel?() == "Measured step 1 of 2"
    }
    let first = try #require(node("timing")?.accessibilityValueDescription?())
    #expect(first.contains("Start +0 ms from the first measured step") && first.contains("Took 200 ms"))
    #expect(first.contains("25") && first.contains("of measured tool time in this list"))
    try #require(node("back")?.accessibilityPerformPress?() == true)
    for index in [1, 2] {
        try await open(index)
        #expect(node("timing") == nil)
        try #require(node("back")?.accessibilityPerformPress?() == true)
    }
    try await open(3)
    try await a923Until("the failed step uses its own measurements") {
        node("timing")?.accessibilityLabel?() == "Measured step 2 of 2"
    }
    let last = try #require(node("timing")?.accessibilityValueDescription?())
    #expect(last.contains("Start +300 ms") && last.contains("Took 600 ms") && last.contains("75"))
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a4462-measured-step.png")

    let edit = try #require(box.states[agent.id]?.entries.firstIndex { $0.id == "edit" })
    box.states[agent.id]?.entries[edit].turnID = "replacement"
    link.objectWillChange.send()
    try await a923Until("a replaced turn retires the timing with the inspector") {
        node("timing") == nil && node("output") == nil && node("3") != nil
    }
}
