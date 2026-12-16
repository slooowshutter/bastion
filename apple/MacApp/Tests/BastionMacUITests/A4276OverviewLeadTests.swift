import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4276Overview(
    _ check: @MainActor (FixtureDock, DashboardController, DashboardAgent, DashboardAgent) async throws -> Void
) async throws {
    try await a2206Layout(.classic) {
        let (dock, board) = try a959Window(A959States()) { chips, states in
            var hosts = a959Hosts(chips, states)
            hosts[0].work.chats.removeAll { $0.chatID != "c-ask" && $0.chatID != "c-run" }
            var sub = a959Chat("helper", "w-alpha", state: .running, minutesAgo: 1)
            sub.parentChatID = "c-ask"
            hosts[0].work.chats.append(sub)
            hosts[1].work.chats = []
            return hosts
        }
        let window = try #require(dock.dock.window)
        defer { window.close() }
        try #require(!window.isVisible && !window.isKeyWindow)
        let model = board.model
        model.isFixture = true
        model.layout = { .classic }
        model.registeredApp = { nil }
        model.needsYou.send = { _, _, done in Issue.record("Selection answered a question"); done(nil) }
        model.openChat = { _ in Issue.record("Selection opened a chat") }
        window.setContentSize(NSSize(width: 1512, height: 1500))
        model.page = .overview
        model.refresh()
        dock.root.layoutSubtreeIfNeeded()
        let ask = try #require(model.shownLeads.first { $0.id == "c-ask" })
        let run = try #require(model.shownLeads.first { $0.id == "c-run" })
        let watches = dock.chat.followedChats
        try await check(dock, board, ask, run)
        #expect(dock.chat.followedChats == watches)
        #expect(!window.isVisible && !window.isKeyWindow && window.attachedSheet == nil)
    }
}

@MainActor @Test func a4276_onlyUnmodifiedKeysOnTheCurrentVisibleLeadSelectIt() async throws {
    try await a4276Overview { dock, board, ask, run in
        let model = board.model
        let keys = OverviewLeadKeys(run, in: model)
        @MainActor func press(_ key: KeyEquivalent, _ modifiers: EventModifiers = [], phase: KeyPress.Phases = .down,
                              focus: OverviewLeadKeys.Focus? = .card) -> Bool {
            keys.handle(key, modifiers: modifiers, phase: phase, focus: focus, visible: true)
        }
        try #require(model.openLead?.id == ask.id)
        for key in [KeyEquivalent.return, .space] {
            #expect(!press(key, focus: nil))
            #expect(!press(key, focus: .open))
            #expect(!press(key, phase: .repeat))
            #expect(!press(key, phase: .up))
            for modifier in [EventModifiers.command, .option, .control, .shift] {
                #expect(!press(key, modifier))
            }
        }
        #expect(!press(.escape))
        #expect(!keys.press(visible: false))
        let child = try #require(ask.children.first)
        #expect(!OverviewLeadKeys(child, in: model).press(visible: true))
        let cover = NSView(frame: dock.root.bounds)
        dock.root.addSubview(cover)
        #expect(!press(.return))
        cover.removeFromSuperview()
        #expect(model.openLead?.id == ask.id)
        try #require(press(.return))
        #expect(model.openLead?.id == run.id)
        let waiting = OverviewLeadKeys(ask, in: model)
        #expect(waiting.handle(.space, modifiers: [], phase: .down, focus: .card, visible: true))
        #expect(model.openLead?.id == ask.id && model.page == .overview)
        model.filter = .needsYou
        #expect(!press(.space))
        model.filter = .all
        #expect(!press(.return))
        let previous = OverviewLeadKeys(run, in: model)
        model.showProjects()
        #expect(!previous.press(visible: true))
        model.leaveProjects()
        #expect(!previous.press(visible: true))
        let old = OverviewLeadKeys(run, in: model)
        let hosts = dock.chat.hosts()
        var changed = hosts
        changed[0].work.workspaces.removeAll { $0.workspaceID == run.workspaceID }
        dock.chat.hosts = { [changed] in changed }
        #expect(!old.press(visible: true))
        dock.chat.hosts = { hosts }
        model.cameForward()
        #expect(!old.press(visible: true))
        #expect(model.chosenLead == ask.id)
    }
}

@MainActor @Test func a4276_voiceOverSelectsTheLeadAndOpenRemainsAnIndependentButton() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    try await a4276Overview { dock, board, ask, run in
        @MainActor func node(_ id: String) -> AnyObject? {
            dock.root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let next = stack.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == id { return next }
                stack += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        let model = board.model
        var opened: [String] = []
        model.openChat = { opened.append($0.id) }
        let card = "dashboard.lead." + run.id
        let open = "dashboard.lead.open." + ask.id
        try await a923Until("two separate destinations on the hidden Overview") {
            node(card) != nil && node(open) != nil
        }
        #expect(model.openLead?.id == ask.id)
        try #require(node(card)?.accessibilityPerformPress?() == true)
        try await a923Until("the requested lead only") {
            model.openLead?.id == run.id && node(card)?.isAccessibilitySelected?() == true
        }
        #expect(opened.isEmpty)
        try #require(node(open)?.accessibilityPerformPress?() == true)
        try await a923Until("Open keeps the original chat route") { opened == [ask.id] }
        #expect(model.chosenLead == run.id && model.page == .overview)
    }
}
