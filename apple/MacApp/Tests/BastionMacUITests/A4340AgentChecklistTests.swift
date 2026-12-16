import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4340Entry(_ id: String, _ output: String, _ status: BNToolStatus = .completed,
                        cut: Bool = false, hidden: Bool = false) -> ChatEntry {
    let item = BNItem.with {
        $0.itemID = id
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.title = "Routes.swift"
        $0.inputJson = #"{"file_path":"Input.swift"}"#
        $0.status = status
        $0.output = output
        $0.outputCut = cut
        $0.redacted = hidden
    }
    return ChatEntry(id: id, turnID: "turn", tsMs: a959NowMs, body: .item(item))
}

@MainActor @Test func a4340_notionChecklistShowsOnlyCurrentWholeResultsAndRestoresFocus() async throws {
    let dock = try FixtureDock.chat()
    let shown = try #require(dock.chat.shown)
    let record = try #require(dock.chat.record(of: shown))
    let agent = DashboardAgent(id: shown.chatID, hostID: shown.hostID, workspaceID: shown.workspaceID,
                               name: "Reader", model: record.model, task: "Find routes", status: .running)
    let box = A959States()
    var state = ChatState()
    state.chat = record
    state.chat.state = .running
    state.entries = [
        a4340Entry("first", "  **North**  \r\nSecond line"),
        a4340Entry("second", "South"),
        a4340Entry("cut", "Incomplete", cut: true),
        a4340Entry("masked", "Looks safe\nRead .env in this folder"),
        a4340Entry("live", "Partial", .running),
        a4340Entry("pending", "Not yet", .pending),
    ]
    box.states[agent.id] = state
    dock.chat.sampleState = { box.states[$0] }
    let model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
    model.page = .agents
    model.layout = { .classic }
    model.read = { DashboardState(leads: [agent]) }
    model.refresh()
    let link = AgentsLink(chat: dock.chat)
    link.pin(agent.id)
    link.appeared()
    defer { link.disappeared() }
    let detail = link.detail(of: agent, timeZone: model.timeZone, locale: model.locale)
    try #require(detail.steps.map(\.id) == state.entries.map(\.id))
    let source = try #require(link.toolSource(agent))
    let view = AgentsSteps(model: model, link: link, detail: detail, choices: detail.steps.map {
        AgentsStepChoice(step: $0, source: source, visit: link.accessVisit)
    })
    let root = NSHostingView(rootView: view.padding())
    let window = host(root, size: NSSize(width: 340, height: 480))
    defer { window.close() }
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    @MainActor func node(_ suffix: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let child = pending.popLast() {
            guard seen.insert(ObjectIdentifier(child)).inserted else { continue }
            if child.accessibilityIdentifier?() == "dashboard.agents.step." + suffix { return child }
            pending += ((child.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    @MainActor func labels() -> [String] {
        detail.steps.indices.compactMap { node(String($0))?.accessibilityLabel?() }
    }
    let classic = detail.steps.map { "Inspect \($0.label), \($0.activity.label)" }
    try await a923Until("Classic keeps only the original labels and statuses") { labels() == classic }
    var notion = classic
    notion[0] += ", **North**"
    notion[1] += ", South"
    model.layout = { .notion }
    model.objectWillChange.send()
    try await a923Until("only the first lines of the two completed calls") { labels() == notion }
    try #require(node("1")?.accessibilityPerformPress?() == true)
    try await a923Until("Back has focus in the second inspector") {
        node("back")?.isAccessibilityFocused?() == true && node("output") != nil
    }
    window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
    try await a923Until("Escape restores the focused row and both results") {
        node("1")?.isAccessibilityFocused?() == true && labels() == notion
    }

    var missingFirst = notion
    missingFirst[0] = classic[0]
    var changed = state.entries[0]
    changed.turnID = "later"
    var streaming = state.entries[0]
    streaming.isStreaming = true
    for invalid in [changed, streaming, a4340Entry("first", "Hidden", hidden: true),
                    a4340Entry("first", "   \nSkip this"), a4340Entry("first", "No result", .failed),
                    a4340Entry("first", "Partial result", .running)] {
        box.states[agent.id]?.entries[0] = invalid
        link.objectWillChange.send()
        try await a923Until("the unavailable call cannot borrow the next result") {
            labels() == missingFirst
        }
        box.states[agent.id] = state
        link.objectWillChange.send()
        try await a923Until("the original calls return") { labels() == notion }
    }
    box.states[agent.id]?.approvals = [ChatApproval(itemID: "ask", request: a959Request("ask"))]
    link.objectWillChange.send()
    try await a923Until("a new approval conceals every result") { labels() == classic }
    box.states[agent.id] = state
    link.objectWillChange.send()
    try await a923Until("the approval resolves") { labels() == notion }
    box.states[agent.id]?.chat.nativeSessionID += "-replaced"
    link.objectWillChange.send()
    try await a923Until("a different session conceals every result") { labels() == classic }
    box.states[agent.id] = state
    link.objectWillChange.send()
    try await a923Until("the original session returns") { labels() == notion }
    link.pin(agent.id)
    try await a923Until("a new visit invalidates every original choice") { labels() == classic }
    #expect(!window.isVisible)
}
