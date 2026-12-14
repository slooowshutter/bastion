import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let failedItem4140 = "dash-failed-chat-at-work-child"

@MainActor private func a4140Scene(
    _ test: @MainActor (AppModel, DashboardModel) async throws -> Void
) async throws {
    try await withFixApp { app, dock in
        try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }]
        work.workspaces = [a959Workspace("workspace", "Research")]
        let lead = a959Chat("lead", "workspace", state: .idle, minutesAgo: 2)
        var child = a959Chat("child", "workspace", state: .exited, minutesAgo: 1)
        child.parentChatID = lead.chatID
        child.lastSeq = 10
        child.lastTurn.status = .failed
        child.lastTurn.seq = 8
        child.lastTurn.completedMs = child.activeMs
        work.chats = [lead, child]
        app.hosts["rec-box"]?.work = work
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .agents, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        board.view.window?.makeFirstResponder(nil)
        try #require(model.atWorkFailures.map(\.id) == ["child"])
        try await test(app, model)
        #expect(dock.controller.window?.isVisible != true)
    }
}

private struct A4140Header: View {
    let model: DashboardModel
    let width: CGFloat
    @FocusState private var focus: DashboardPageFocus?

    var body: some View {
        DashboardHeader(model: model, width: width, notion: true, focus: $focus)
    }
}

@MainActor @Test func a4140_headerAndNativeMenuKeepFailuresDistinctFromCurrentWork() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }
    try await a4140Scene { app, model in
        model.openChat = { _ in Issue.record("Opening a menu navigated to a chat") }
        let original = try #require(app.hosts["rec-box"]?.work)
        var mixed = original
        mixed.chats.append(a959Chat("running", "workspace", state: .running, minutesAgo: 1))
        mixed.chats.append(a959Chat("request", "workspace", minutesAgo: 1))
        for width: CGFloat in [320, 1512] {
            app.hosts["rec-box"]?.work = original
            model.refresh()
            let view = NSHostingView(rootView: A4140Header(model: model, width: width))
            view.sizingOptions = []
            let window = host(view, size: NSSize(width: width, height: DashboardMetrics.header))
            defer { window.close() }
            @MainActor func pill(_ expected: String) -> Bool {
                view.layoutSubtreeIfNeeded()
                var pending: [AnyObject] = [view]
                var seen = Set<ObjectIdentifier>()
                while let item = pending.popLast() {
                    guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                    if item.accessibilityIdentifier?() == "dash-at-work", let frame = item.accessibilityFrame?() {
                        return item.accessibilityLabel?() == expected && frame.width > 0
                            && frame.minX >= window.frame.minX && frame.maxX <= window.frame.maxX
                    }
                    pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return false
            }
            try await a923Until("a failed agent alone at \(width)") { pill("At work: 0 running, 0 need you, 1 failed") }
            #expect(model.needsYouPageCount == 0)
            let failed = model.makeAtWorkMenu()
            try #require(failed.items.map(\.title) == ["Failed", "Chat child"])
            #expect(!failed.items[0].isEnabled && failed.items[1].identifier?.rawValue == failedItem4140)
            app.hosts["rec-box"]?.work = mixed
            model.refresh()
            try await a923Until("all three independent counts at \(width)") {
                pill("At work: 1 running, 1 need you, 1 failed")
            }
            #expect(model.waitingCount == 1 && model.needsYouPageCount == 1)
            let menu = model.makeAtWorkMenu()
            let groups = menu.items.filter { !$0.isSeparatorItem && !$0.isEnabled }.map(\.title)
            #expect(groups == ["Needs you", "Running", "Failed"])
            #expect(menu.items.last?.identifier?.rawValue == failedItem4140)
            #expect(!window.isVisible)
        }
    }
}

@MainActor @Test func a4140_onlyAnExplicitCurrentClickOpensTheObservedFailedChildOnce() async throws {
    try await a4140Scene { app, model in
        var opened: [String] = []
        model.openChat = { opened.append($0.id) }
        let original = try #require(app.hosts["rec-box"])
        @MainActor func choose(_ menu: NSMenu) throws {
            let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == failedItem4140 })
            try #require(menu.items[index].isEnabled)
            menu.performActionForItem(at: index)
        }
        let keys = DashboardPageKeys(model)
        var shown = 0, restored = 0
        let present: (NSMenu) -> Bool = { menu in
            #expect(menu.items.last?.identifier?.rawValue == failedItem4140)
            shown += 1
            return false
        }
        #expect(!keys.handle(.atWork, focused: nil, key: .return, modifiers: [], present: present))
        #expect(!keys.handle(.atWork, focused: .atWork, key: .space, modifiers: .command, present: present))
        let handled = keys.handle(.atWork, focused: .atWork, key: .return, modifiers: [], present: present) { restored += 1 }
        #expect(handled && shown == 1 && restored == 1 && model.activeAtWorkMenu == nil && opened.isEmpty)
        let previous = model.makeAtWorkMenu()
        let current = model.makeAtWorkMenu()
        try choose(previous)
        #expect(opened.isEmpty)
        try choose(current)
        try choose(current)
        #expect(opened == ["child"] && model.page == .agents)
        let stale = model.makeAtWorkMenu()
        model.cameForward()
        try choose(stale)
        let hidden = model.makeAtWorkMenu()
        model.needsYou.windowHidden = true
        try choose(hidden)
        model.needsYou.windowHidden = false
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.chats[1].lastTurn.seq += 1 },
            { $0.work.chats[1].lastSeq += 1 },
            { $0.work.chats[1].lastTurn.durationMs = 0 },
            { $0.work.chats[1].lastTurn.status = .completed },
            { $0.work.chats[1].pendingApprovals = 1 },
            { $0.work.chats[1].nativeSessionID = "replacement" },
            { $0.work.chats[1].state = .running },
            { $0.work.workspaces[0].state = .moving },
            { $0.state.epoch = nil },
            { $0.welcomeHostID = "other" },
        ] {
            let menu = model.makeAtWorkMenu()
            var changed = original
            change(&changed)
            app.hosts["rec-box"] = changed
            try choose(menu)
            app.hosts["rec-box"] = original
        }
        #expect(opened == ["child"])
        app.hosts["rec-box"]?.work.chats[1].clearLastTurn()
        let older = a959Failed(original.work.chats[1])
        app.chat.sampleState = { $0 == "child" ? older : nil }
        model.refresh()
        #expect(model.count(.failed) == 1 && model.atWorkFailures.isEmpty)
        #expect(model.makeAtWorkMenu().items.map(\.title) == ["No agent works right now."])
    }
}
