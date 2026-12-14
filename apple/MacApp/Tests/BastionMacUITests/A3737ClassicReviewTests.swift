import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3737Reading(_ test: @MainActor () async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    try await test()
}

@MainActor private func a3737Node(_ dashboard: DashboardController, _ identifier: String, note: ((String) -> Void)? = nil) -> AnyObject? {
    dashboard.view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [dashboard.view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if let id = node.accessibilityIdentifier?() {
            if id == identifier { return node }
            note?(id)
        }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

private let a3737Review = "dashboard.needs.c-ask.review"

@MainActor private func a3737Show(_ dock: FixtureDock, _ dashboard: DashboardController) throws {
    let group = try #require(dock.view.model.group(holding: DashboardController.panelID))
    dock.view.change { $0.maximize(group.id) }
    let model = dashboard.model
    model.layout = { .classic }
    model.needsYou.uptime = { ProcessInfo.processInfo.systemUptime }
    model.page = .overview
    model.refresh()
    dock.root.layoutSubtreeIfNeeded()
}

@MainActor private func a3737Open(_ scene: A3725Scene) async throws -> NeedsYouItem {
    let model = scene.model
    try a3737Show(scene.dock, scene.dashboard)
    let agent = try scene.agent
    try await a923Until("the live question in Overview") { model.state.asks.first?.follow != nil }
    let item = try #require(model.inboxApproval(for: agent))
    let key = try #require(item.frontKey)
    #expect(model.needsYou.shown[key] == nil)
    do {
        try await a923Until("separate Classic review button") { a3737Node(scene.dashboard, a3737Review) != nil }
    } catch {
        var ids: [String] = []
        _ = a3737Node(scene.dashboard, a3737Review) { ids.append($0) }
        Attachment.record(ids.joined(separator: "\n"), named: "a3737-controls.txt")
        try a3737Snapshot(scene.dashboard, "missing")
        throw error
    }
    try #require(a3737Node(scene.dashboard, a3737Review)?.accessibilityPerformPress?() == true)
    try await a923Until("whole request and button locations") {
        scene.dock.root.layoutSubtreeIfNeeded()
        return model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
    }
    try await a959ScrollIntoView(scene.dock, scene.dashboard, key)
    try await a923Until("Classic request armed after becoming fully visible") {
        scene.dock.root.layoutSubtreeIfNeeded()
        return model.needsYouArmed(key, card: item.frontCard)
    }
    return item
}

@MainActor private func a3737Snapshot(_ dashboard: DashboardController, _ name: String) throws {
    let view = dashboard.view
    view.layoutSubtreeIfNeeded()
    Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3737-\(name).png")
}

@MainActor @Test func a3737_followedQuestionOpensExplicitlySendsOnceAndFoldsAfterResolution() async throws {
    try await a3737Reading {
        try await a3725Scene { scene in
            let original = await scene.wire.host.subscribed
            let item = try await a3737Open(scene)
            let key = try #require(item.frontKey)
            let button = try a959Button(item, "Deny")
            let id = HomeOverviewID.button(button.id)
            try await a923Until("readable Deny button") { a3737Node(scene.dashboard, id)?.isAccessibilityEnabled?() == true }
            #expect(await scene.wire.requests().isEmpty)
            let place = try #require(scene.model.needsYou.places[key])
            try #require(a3737Node(scene.dashboard, id)?.accessibilityPerformPress?() == true)
            try await a923Until("the Deny button ran") {
                scene.model.needsYou.answers[key] != nil || scene.model.needsYou.refusal != nil
            }
            try await a923Until("the live host received one answer") {
                if scene.model.needsYouAnswer(key).error != nil || scene.model.needsYou.refusal != nil { return true }
                return await scene.wire.requests() == ["ask"]
            }
            scene.dock.root.layoutSubtreeIfNeeded()
            #expect(scene.model.needsYou.places[key] == place)
            #expect(scene.model.needsYouAnswer(key).error == nil)
            #expect(scene.model.needsYou.refusal == nil)
            #expect(!scene.model.perform(button.action, for: item))
            #expect(scene.model.needsYouAnswer(key).sending)
            #expect(await a959Answers(scene.wire) == ["c-ask ask deny"])
            #expect(await scene.wire.host.subscribed == original)
            #expect(scene.chat.slots["c-ask"] == nil)
            try await a923Until("Sending while the watch is pending") {
                a3737Node(scene.dashboard, HomeOverviewID.button("sending")) != nil
            }
            try a3737Snapshot(scene.dashboard, "sending")
            try await scene.send(nil, seq: 2)
            scene.hosts[0].work.chats[0].pendingApprovals = 0
            scene.hosts[0].work.chats[0].state = .running
            scene.model.refresh()
            try await a923Until("the answered review folded away") {
                scene.dock.root.layoutSubtreeIfNeeded()
                return scene.model.needsYou.shown[key] == nil && a3737Node(scene.dashboard, a3737Review) == nil
            }
            scene.model.filter = .failed
            try await a923Until("Classic empty state") {
                a3737Node(scene.dashboard, "dashboard.needs.empty") != nil
            }
        }
    }
}

@MainActor @Test func a3737_narrowDisclosureRearmsAndRejectsCoveredChangedAndHiddenCards() async throws {
    try await a3737Reading {
        try await a3725Scene { scene in
            scene.dock.dock.controller.window?.setContentSize(NSSize(width: 940, height: 1500))
            let item = try await a3737Open(scene)
            let key = try #require(item.frontKey)
            let allow = try a959Button(item, "Allow")
            let model = scene.model
            let first = try #require(model.needsYou.shown[key]?.token)
            try #require(a3737Node(scene.dashboard, a3737Review)?.accessibilityPerformPress?() == true)
            try await a923Until("collapsed disclosure unregistered") { model.needsYou.shown[key] == nil }
            #expect(!model.perform(allow.action, for: item))
            try #require(a3737Node(scene.dashboard, a3737Review)?.accessibilityPerformPress?() == true)
            try await a923Until("reopened as a new card") {
                scene.dock.root.layoutSubtreeIfNeeded()
                return model.needsYou.inView.contains(key) && model.needsYou.shown[key]?.token != first
            }
            #expect(!model.needsYouArmed(key))
            let root = scene.dock.root
            let overlay = NSView(frame: root.bounds)
            root.addSubview(overlay)
            model.needsYou.cover.look()
            try await a923Until("overlay covered Classic") { model.needsYou.cover.covered }
            #expect(!model.perform(allow.action, for: item))
            overlay.removeFromSuperview()
            model.needsYou.cover.look()
            try await a923Until("rearmed after overlay") { model.needsYouArmed(key) }
            try a3737Snapshot(scene.dashboard, "narrow")
            try await scene.send(nil, seq: 2)
            try await scene.send(a959Request("ask", input: #"{"command":"swift build"}"#, options: [.allowOnce, .deny]), seq: 3)
            model.refresh()
            #expect(!model.perform(allow.action, for: item))
            try await a923Until("changed question starts collapsed") {
                scene.dock.root.layoutSubtreeIfNeeded()
                return model.needsYou.shown[key] == nil && a3737Node(scene.dashboard, a3737Review) != nil
            }
            #expect(await scene.wire.requests().isEmpty)
        }
    }
}

@MainActor @Test func a3737_filterChangeBeforeDispatchAndDuplicateChatsRefuseInlineApproval() async throws {
    try await a3737Reading {
        try await a3725Scene { scene in
            let item = try await a3737Open(scene)
            let key = try #require(item.frontKey)
            let model = scene.model
            let answer = try a959Button(item, "Allow")
            try #require(model.perform(answer.action, for: item))
            model.filter = .running
            try await a923Until("filtered question cannot dispatch") { !model.needsYouAnswer(key).sending }
            #expect(await scene.wire.requests().isEmpty)
            model.filter = .all
            let duplicate = scene.record
            scene.hosts[1].work.chats = [duplicate]
            model.refresh()
            #expect(model.inboxApproval(for: item.agent) == nil)
            #expect(!model.perform(answer.action, for: item))
            #expect(await scene.wire.requests().isEmpty)
        }
    }
}

@MainActor @Test func a3737_failedRowKeepsItsChatActionOnly() async throws {
    try await a3737Reading {
        let (dock, dashboard) = try a959Window(A959States())
        dock.dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        try a3737Show(dock, dashboard)
        dashboard.model.filter = .failed
        let failed = try a959Item(dashboard, "c-fail")
        let retry = try a959Button(failed, "Retry")
        #expect(retry.isOn)
        try await a923Until("failed agent in Classic inbox") { a3737Node(dashboard, "dashboard.needs.c-fail") != nil }
        #expect(a3737Node(dashboard, "dashboard.needs.c-fail.review") == nil)
        try #require(a3737Node(dashboard, "dashboard.needs.c-fail")?.accessibilityPerformPress?() == true)
        try await a923Until("opened failed chat on the correct machine") {
            dock.chat.shown?.chatID == failed.agent.id && dock.chat.shown?.hostID == failed.agent.hostID
        }
    }
}

@MainActor @Test func a3737_openingTheChatRemovesTheInlineReviewOnHandoff() async throws {
    try await a3737Reading {
        try await a3725Scene { scene in
            let item = try await a3737Open(scene)
            try #require(a3737Node(scene.dashboard, "dashboard.needs.c-ask")?.accessibilityPerformPress?() == true)
            try await a923Until("foreground pane adopted the watched question") {
                scene.chat.shown?.chatID == item.agent.id && scene.chat.shown?.hostID == item.agent.hostID
            }
            scene.dock.dock.controller.openDashboard(page: .overview)
            scene.model.refresh()
            #expect(scene.model.inboxApproval(for: item.agent) == nil)
            #expect(a3737Node(scene.dashboard, a3737Review) == nil)
            #expect(await scene.wire.requests().isEmpty)
        }
    }
}
