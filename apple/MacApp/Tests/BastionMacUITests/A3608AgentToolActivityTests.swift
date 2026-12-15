import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3608Entry(_ id: String, kind: BNToolKind = .read, status: BNToolStatus, title: String = "Scores.swift", hidden: Bool = false) -> ChatEntry {
    let item = BNItem.with {
        $0.itemID = id
        $0.kind = .toolCall
        $0.toolKind = kind
        $0.status = status
        $0.title = title
        $0.redacted = hidden
    }
    return ChatEntry(id: id, turnID: "turn", tsMs: a959NowMs, body: .item(item))
}

private func a3608History() -> ChatState {
    var state = ChatState()
    for seq in 1...2 {
        var event = BNAgentEvent()
        event.seq = UInt64(seq)
        event.turnID = "turn"
        event.itemID = "edit"
        event.tsMs = a959NowMs + UInt64(seq) * 2_000
        event.itemCompleted.item = .with {
            $0.itemID = "edit"
            $0.kind = .toolCall
            $0.toolKind = .edit
            $0.title = "Scores.swift"
            $0.status = seq == 1 ? .running : .completed
        }
        ChatStore.apply(&state, event)
    }
    state.entries += [
        a3608Entry("one", status: .running),
        a3608Entry("two", status: .running),
        a3608Entry("three", status: .completed),
        a3608Entry("fail", kind: .search, status: .failed),
        a3608Entry("pending", kind: .fetch, status: .pending),
        a3608Entry("denied", kind: .execute, status: .declined),
        a3608Entry("hidden", status: .running, hidden: true),
        a3608Entry("unknown", status: .unspecified),
        a3608Entry("private", kind: .other, status: .cancelled, title: ".env"),
    ]
    state.chat = a959Chat("leader", "w-alpha", state: .running, minutesAgo: 1)
    return state
}

@MainActor @Test func a3608_loadedCountsStatusAndTimingUseOnlyVerifiedCalls() throws {
    let agent = DashboardAgent(id: "leader", hostID: "this", workspaceID: "w-alpha", name: "Alpha", model: "", task: "Scores", status: .running)
    let detail = AgentsData.detail(of: agent, state: a3608History(), moved: nil, timeZone: .gmt, locale: .current)
    let tools = Dictionary(uniqueKeysWithValues: detail.tools.map { ($0.kind, $0) })
    #expect(detail.steps.count == AgentsData.stepCount)
    #expect(detail.tools.reduce(0) { $0 + $1.calls } == 8)
    #expect(tools[.read]?.calls == 3 && tools[.read]?.summary == "2 running")
    #expect(tools[.search]?.summary == "Failed")
    #expect(tools[.terminal]?.summary == "Denied")
    #expect(tools[.web]?.summary == "Pending" && tools[.web]?.running == 0)
    #expect(tools[.edit]?.summary == "Last call 2s")
    #expect(detail.steps.first?.activity.duration == nil)
    #expect(!detail.steps.contains { $0.label.contains(".env") })
    #expect(!detail.tools.contains { $0.kind.name.contains(".env") })
    #expect(detail.steps.last?.activity.label == "Stopped")
    var single = a3608History()
    single.entries = Array(single.entries.prefix(1))
    let edit = AgentsData.detail(of: agent, state: single, moved: nil, timeZone: .gmt, locale: .current)
    #expect(edit.steps.first?.activity.duration == edit.tools.first?.latest.duration)
    #expect(edit.steps.first?.activity.duration == "2s")
}

@MainActor private func a3608Window() throws -> (FixtureDock, DashboardController) {
    let (window, dashboard) = try a959Window(A959States()) { chips, states in
        var hosts = a959Hosts(chips, states)
        let lead = a3608History()
        hosts[0].work.chats = [lead.chat]
        states.states = [lead.chat.chatID: lead]
        for id in ["first", "last"] {
            var child = a959Chat(id, "w-alpha", state: .running, minutesAgo: 1)
            child.parentChatID = "leader"
            hosts[0].work.chats.append(child)
            var held = ChatState()
            held.chat = child
            states.states[id] = held
        }
        return hosts
    }
    let model = dashboard.model
    model.isFixture = true
    model.page = .agents
    model.refresh()
    let link = AgentsLink.of(model)
    link.pin("leader")
    model.needsYou.send = { _, _, done in Issue.record("Unexpected answer"); done(nil) }
    model.openChat = { _ in Issue.record("Unexpected chat activation") }
    window.root.layoutSubtreeIfNeeded()
    return (window, dashboard)
}

@MainActor @Test func a3608_focusWrapsWithinTheCurrentTeamAndRefusesStaleGroupsOrModifierKeys() async throws {
    let (window, dashboard) = try a3608Window()
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let lead = try #require(AgentsData.agent("leader", in: model.state))
    let first = try #require(lead.children.first)
    try await a923Until("a visible Agents family") {
        window.root.layoutSubtreeIfNeeded()
        return link.arming.onScreen && link.chat === window.chat
    }
    let team = AgentsFamily(lead: lead, front: lead, model: model, link: link)
    #expect(team.neighbor(of: "leader", key: .leftArrow, modifiers: [], rtl: false)?.id == "last")
    #expect(team.neighbor(of: "leader", key: .rightArrow, modifiers: [], rtl: true)?.id == "last")
    #expect(team.neighbor(of: "last", key: .downArrow, modifiers: [], rtl: false)?.id == "leader")
    #expect(team.neighbor(of: "leader", key: .upArrow, modifiers: [], rtl: false)?.id == "last")
    #expect(team.neighbor(of: "first", key: .home, modifiers: [], rtl: false)?.id == "leader")
    #expect(team.neighbor(of: "first", key: .end, modifiers: [], rtl: false)?.id == "last")
    #expect(team.neighbor(of: nil, key: .end, modifiers: [], rtl: false) == nil)
    #expect(team.neighbor(of: "other", key: .home, modifiers: [], rtl: false) == nil)
    #expect(team.neighbor(of: "first", key: .return, modifiers: [], rtl: false) == nil)
    for flags in [EventModifiers.control, .command, .option, .shift] {
        #expect(team.neighbor(of: "first", key: .rightArrow, modifiers: flags, rtl: false) == nil)
    }
    try #require(team.canSelect(first, model: model, link: link))
    let original = window.work.hosts()
    var changed = original
    changed[0].work.chats.removeLast()
    window.work.hosts = { [changed] in changed }
    #expect(!team.canSelect(first, model: model, link: link))
    window.work.hosts = { original }
    link.focus(lead.project?.id)
    #expect(!team.canSelect(first, model: model, link: link))
    link.focus(nil)
    link.disappeared()
    #expect(!team.canSelect(first, model: model, link: link))
    #expect(model.page == .agents && link.pinned == lead.id)
}

@MainActor private func a3608Node(_ label: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var pending = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = pending.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        let value: (() -> Any?)? = node.accessibilityValue
        if node.accessibilityLabel?() == label || value?() as? String == label { return node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3608_familyButtonsChangeTheWholePageAndCloseTheLoadedCalls() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let (window, dashboard) = try a3608Window()
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let view = dashboard.view
    let lead = try #require(AgentsData.agent("leader", in: model.state))
    link.focus(lead.project?.id)
    link.pin(lead.id)
    try await a923Until("the live tool source") {
        window.root.layoutSubtreeIfNeeded()
        return link.toolSource(lead) != nil && link.arming.onScreen
    }
    for width in [360, 1190] {
        view.frame = NSRect(x: 0, y: 0, width: width, height: 1390)
        view.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3608-\(width).png")
        // A static Text can expose its explicit VoiceOver summary as AXValue, or
        // expose the two pieces of the header as individual static values.
        let summary = a3608Node("2 running, 8 loaded calls. Current permissions may differ.", in: view)
        let observed = a3608Node("6 tools · 8 calls", in: view)
        let activity = a3608Node("2 running · Loaded history only. Current permissions may differ.", in: view)
        #expect(summary != nil || (observed != nil && activity != nil))
        let tile = try #require(a3608Node("Show loaded calls for Read, 3", in: view))
        let value: (() -> Any?)? = tile.accessibilityValue
        #expect(value?() as? String == "2 running")
    }
    try #require(a3608Node("Show loaded calls for Read, 3", in: view)?.accessibilityPerformPress?() == true)
    try await a923Until("the list opens") { a3608Node("Back to tools", in: view) != nil }
    try #require(a3608Node("Switch to Chat first", in: view)?.accessibilityPerformPress?() == true)
    try await a923Until("the old history disappears") {
        a3608Node("Back to tools", in: view) == nil && link.pinned == "first"
    }
    #expect(link.front(in: link.visible(in: model.state))?.id == "first")
    #expect(link.projectID == lead.project?.id && !link.arming.isArmed)
    #expect(a3608Node("Switch to Chat first", in: view)?.isAccessibilitySelected?() == true)
}

@MainActor @Test func a3608_sameSizedReplacementCannotLeaveHiddenActivityInTheSummary() throws {
    let dock = try FixtureDock.chat()
    let shown = try #require(dock.chat.shown)
    let record = try #require(dock.chat.record(of: shown))
    var state = a3608History()
    state.chat = record
    state.entries = [a3608Entry("call", status: .running)]
    let box = A959States()
    box.states[record.chatID] = state
    dock.chat.sampleState = { box.states[$0] }
    let link = AgentsLink(chat: dock.chat)
    let agent = DashboardAgent(id: record.chatID, hostID: shown.hostID, workspaceID: record.workspaceID,
                               name: "Reader", model: "", task: "Read", status: .running)
    let active = link.detail(of: agent, timeZone: .gmt, locale: .current)
    try #require(active.tools.first?.summary == "Running")
    box.states[record.chatID]?.entries = [a3608Entry("call", status: .running, hidden: true)]
    let hidden = link.detail(of: agent, timeZone: .gmt, locale: .current)
    #expect(hidden.tools.isEmpty && hidden.steps.isEmpty)
    box.states[record.chatID]?.entries = [a3608Entry("call", status: .completed)]
    let finished = link.detail(of: agent, timeZone: .gmt, locale: .current)
    #expect(finished.tools.first?.running == 0 && finished.tools.first?.summary == "Done")
    #expect(finished.steps.first?.activity.duration == nil)
}
