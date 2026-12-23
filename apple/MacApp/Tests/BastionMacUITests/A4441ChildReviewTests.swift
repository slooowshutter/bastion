import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4441Scene(_ test: @MainActor (A3725Scene, NeedsYouItem) async throws -> Void) async throws {
    let wire = try await A929Host()
    do {
        let scene = try A3725Scene(wire)
        defer { scene.readers.forEach { $0.cancel() } }
        // Attach the waiting chat before its first real stream reset. Its
        // immediate parent is another child in the flattened Overview tree.
        scene.hosts[0].work.chats[0].parentChatID = "caller"
        var caller = a959Chat("caller", "w-alpha", state: .idle, minutesAgo: 3)
        caller.parentChatID = "lead"
        scene.hosts[0].work.chats += [
            caller, a959Chat("lead", "w-alpha", state: .idle, minutesAgo: 4),
            a959Chat("other", "w-alpha", state: .idle, minutesAgo: 5),
        ]
        let dock = scene.dock
        let group = try #require(dock.view.model.group(holding: DashboardController.panelID))
        dock.view.change { $0.maximize(group.id) }
        let model = scene.model
        model.layout = { .classic }
        model.registeredApp = { nil }
        model.openChat = { _ in Issue.record("Review opened the chat") }
        model.page = .overview
        model.chosenLead = "lead"
        dock.refresh()
        model.refresh()
        try await a923Until("the waiting child's background session") {
            await wire.host.subscribed.contains("session:c-ask")
        }
        await wire.host.resetSession(scene.record)
        try await scene.send(a959Request("ask", options: [.allowOnce, .deny]), seq: 1)
        model.refresh()
        try await a923Until("the child's single live approval") {
            dock.root.layoutSubtreeIfNeeded()
            guard let child = model.openLead?.children.first(where: { $0.id == "c-ask" }) else { return false }
            return model.inboxApproval(for: child) != nil && !model.needsYou.cover.covered
        }
        let child = try scene.agent
        let item = try #require(model.inboxApproval(for: child))
        try await test(scene, item)
    } catch {
        await wire.stop()
        throw error
    }
    await wire.stop()
}

@MainActor @Test func a4441_childReviewRevealsOneUnarmedInboxCardWithoutAnswering() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    try await a4441Scene { scene, item in
        let window = try #require(scene.dashboard.presentationWindow)
        window.setContentSize(NSSize(width: 940, height: 860))
        let model = scene.model
        let subscriptions = await scene.wire.host.subscribed
        let request = try #require(item.frontKey)
        let deny = try a959Button(item, "Deny")
        let answer = HomeOverviewID.button(deny.id)
        let review = "dashboard.sub.review.c-ask"
        @MainActor func nodes(_ id: String) -> [AnyObject] {
            scene.dock.root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [scene.dashboard.view]
            var seen = Set<ObjectIdentifier>()
            var found: [AnyObject] = []
            while let node = stack.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == id { found.append(node) }
                stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return found
        }
        try await a923Until("the child offers Review") { nodes(review).count == 1 }
        let scroll = try a959ScrollView(scene.dashboard)
        let button = try #require(nodes(review).first)
        #expect(button.accessibilityLabel?()?.contains(item.agent.name) == true)
        #expect(nodes("overview.review.c-ask").isEmpty)
        #expect(nodes(answer).isEmpty && model.needsYou.shown[request] == nil)
        try #require(button.accessibilityPerformPress?() == true)
        try await a923Until("the child revealed its single request in the inbox") {
            nodes(answer).count == 1 && model.needsYou.inView.contains(request) && scroll.contentView.bounds.minY > 0
        }
        #expect(!model.needsYouArmed(request))
        #expect(nodes(answer).first?.isAccessibilityEnabled?() == false)
        try #require(nodes("dashboard.needs.c-ask.review").first?.accessibilityPerformPress?() == true)
        try await a923Until("the shared inbox disclosure closes it") {
            nodes(answer).isEmpty && model.needsYou.shown[request] == nil
        }
        #expect(model.page == .overview && model.chosenLead == "lead")
        #expect(model.needsYou.answers.isEmpty && scene.chat.slots["c-ask"] == nil)
        #expect(await scene.wire.host.subscribed == subscriptions)
        #expect(await scene.wire.host.commands.isEmpty)
        #expect(!window.isVisible)
    }
}

@MainActor @Test func a4441_reviewRequiresTheSameLeadCallerChildAndRequestOnTheVisibleVisit() async throws {
    try await a4441Scene { scene, item in
        let model = scene.model
        let child = try scene.agent
        let lead = try #require(model.openLead)
        let parent = try #require(model.agentTargets["caller"])
        let follow = try #require(item.follow)
        let keys = OverviewLeadKeys(lead, in: model)
        @MainActor func allowed() -> Bool {
            keys.canReviewChild(child, parent: parent, follow: follow, visible: true)
        }
        try #require(allowed())
        #expect(!keys.canReviewChild(child, parent: parent, follow: follow, visible: false))
        #expect(!OverviewLeadKeys(child, in: model).canReview(follow, visible: true))
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        model.needsYou.cover.look()
        #expect(!allowed())
        cover.removeFromSuperview()
        model.needsYou.cover.look()
        model.chosenLead = "other"
        #expect(!allowed())
        model.chosenLead = nil
        #expect(model.openLead == lead && !allowed())
        model.chosenLead = "lead"
        let hosts = scene.hosts
        scene.hosts[0].work.chats[1].createdMs += 1
        #expect(!allowed())
        scene.hosts = hosts
        scene.hosts[0].work.chats[2].nativeSessionID = "another lead"
        #expect(!allowed())
        scene.hosts = hosts
        scene.hosts[0].work.chats[0].parentChatID = "lead"
        #expect(!allowed())
        scene.hosts = hosts
        scene.hosts[1].work.chats = [hosts[0].work.chats[1]]
        #expect(!allowed())
        scene.hosts = hosts
        let pairing = try await A929Host()
        let connection = scene.chat.connection
        let host = scene.hostID
        scene.chat.connection = { $0 == host ? pairing.connection : nil }
        #expect(!allowed())
        scene.chat.connection = connection
        #expect(await pairing.host.commands.isEmpty)
        await pairing.stop()
        try #require(allowed())
        model.filter = .running
        model.filter = .all
        #expect(!allowed())
        let restored = OverviewLeadKeys(lead, in: model)
        try #require(restored.canReviewChild(child, parent: parent, follow: follow, visible: true))
        try await scene.send(nil, seq: 2)
        try await scene.send(a959Request("ask", input: #"{"command":"swift build"}"#, options: [.allowOnce, .deny]), seq: 3)
        model.refresh()
        try await a923Until("a fresh follow for the replacement request") {
            guard let next = model.inboxApproval(for: child)?.follow else { return false }
            return next != follow
        }
        #expect(!restored.canReviewChild(child, parent: parent, follow: follow, visible: true))
        #expect(model.needsYou.shown.isEmpty && model.needsYou.answers.isEmpty)
        #expect(await scene.wire.host.commands.isEmpty)
    }
}
