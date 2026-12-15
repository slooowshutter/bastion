import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4385Show(_ scene: A3725Scene) async throws -> NeedsYouItem {
    let dock = scene.dock
    let group = try #require(dock.view.model.group(holding: DashboardController.panelID))
    dock.view.change { $0.maximize(group.id) }
    let model = scene.model
    model.layout = { .classic }
    model.registeredApp = { nil }
    model.openChat = { _ in Issue.record("Review opened a chat") }
    model.page = .overview
    model.refresh()
    let agent = try scene.agent
    try await a923Until("the background request on the Classic page") {
        dock.root.layoutSubtreeIfNeeded()
        return model.inboxApproval(for: agent) != nil && !model.needsYou.cover.covered
    }
    return try #require(model.inboxApproval(for: agent))
}

@MainActor @Test func a4385_narrowTimelineRevealsTheSingleInboxCardWithoutSendingOrSelecting() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    try await a3725Scene { scene in
        let window = try #require(scene.dock.dock.controller.window)
        window.setContentSize(NSSize(width: 940, height: 760))
        let subscriptions = await scene.wire.host.subscribed
        let item = try await a4385Show(scene)
        let request = try #require(item.frontKey)
        let model = scene.model
        let selection = model.chosenLead
        @MainActor func nodes(_ id: String) -> [AnyObject] {
            scene.dock.root.layoutSubtreeIfNeeded()
            var result: [AnyObject] = []
            var stack: [AnyObject] = [scene.dashboard.view]
            var seen = Set<ObjectIdentifier>()
            while let next = stack.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == id { result.append(next) }
                stack += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return result
        }
        let mark = "overview.review.c-ask"
        try await a923Until("one explicit Review on the waiting mark") { nodes(mark).count == 1 }
        let scroll = try a959ScrollView(scene.dashboard)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        let button = try #require(nodes(mark).first)
        #expect(button.accessibilityLabel?()?.contains(item.agent.name) == true)
        #expect(model.needsYou.shown[request] == nil)
        let deny = try a959Button(item, "Deny")
        let id = HomeOverviewID.button(deny.id)
        #expect(nodes(id).isEmpty)
        try #require(button.accessibilityPerformPress?() == true)
        try await a923Until("the page scrolled to the existing request and its controls") {
            nodes(id).count == 1 && model.needsYou.inView.contains(request) && scroll.contentView.bounds.minY > 0
        }
        let token = try #require(model.needsYou.shown[request]?.token)
        #expect(!model.needsYouArmed(request))
        #expect(nodes(id).first?.isAccessibilityEnabled?() == false)
        try #require(nodes(mark).first?.accessibilityPerformPress?() == true)
        #expect(nodes(id).count == 1 && model.needsYou.shown[request]?.token == token)
        try #require(nodes("dashboard.needs.c-ask.review").first?.accessibilityPerformPress?() == true)
        try await a923Until("the same inbox disclosure closes it") {
            nodes(id).isEmpty && model.needsYou.shown[request] == nil
        }
        #expect(model.chosenLead == selection && model.page == .overview)
        #expect(scene.chat.slots["c-ask"] == nil && model.needsYou.answers.isEmpty)
        #expect(await scene.wire.host.subscribed == subscriptions)
        #expect(await scene.wire.host.commands.isEmpty)
        #expect(!window.isVisible)
    }
}

@MainActor @Test func a4385_onlyTheSameVisibleUncoveredVisitAndUniqueFollowCanRevealAQuestion() async throws {
    try await a3725Scene { scene in
        let item = try await a4385Show(scene)
        let model = scene.model
        let follow = try #require(item.follow)
        let lead = try scene.agent
        let keys = OverviewLeadKeys(lead, in: model)
        try #require(keys.canReview(follow, visible: true))
        #expect(!keys.canReview(follow, visible: false))
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        model.needsYou.cover.look()
        #expect(!keys.canReview(follow, visible: true))
        cover.removeFromSuperview()
        model.needsYou.cover.look()
        model.noteNeedsYouWindow(visible: false)
        #expect(!keys.canReview(follow, visible: true))
        model.noteNeedsYouWindow(visible: true)
        model.needsYou.projectID = .init(hostID: scene.hostID, projectID: "other")
        #expect(!keys.canReview(follow, visible: true))
        model.needsYou.projectID = nil
        let hosts = scene.hosts
        scene.hosts[0].work.workspaces[0].createdMs += 1
        #expect(!keys.canReview(follow, visible: true))
        scene.hosts = hosts
        scene.hosts[0].work.chats[0].nativeSessionID = "replacement"
        #expect(!keys.canReview(follow, visible: true))
        scene.hosts = hosts
        scene.hosts[1].work.chats = [hosts[0].work.chats[0]]
        #expect(!keys.canReview(follow, visible: true))
        scene.hosts = hosts
        model.filter = .running
        model.filter = .all
        #expect(!keys.canReview(follow, visible: true))
        let restored = OverviewLeadKeys(lead, in: model)
        try #require(restored.canReview(follow, visible: true))
        scene.hosts[0].work.chats[0].pendingApprovals += 1
        #expect(!restored.canReview(follow, visible: true))
        scene.hosts = hosts
        try await scene.send(nil, seq: 2)
        try await scene.send(a959Request("ask", input: #"{"command":"swift build"}"#, options: [.allowOnce, .deny]), seq: 3)
        model.refresh()
        try await a923Until("replacement under the same request ID") {
            guard let next = model.state.asks.first?.follow else { return false }
            return next != follow
        }
        #expect(!restored.canReview(follow, visible: true))
        #expect(model.needsYou.shown.isEmpty)
        #expect(await scene.wire.host.commands.isEmpty)
    }
}
