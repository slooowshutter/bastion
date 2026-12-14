import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3869Source: Sendable {
    enum Response: Sendable { case line, empty, unsafe, refused }
    let response = Shared(Response.line)
    let beforeReply = Shared<(@MainActor @Sendable () -> Void)?>(nil)
    let reads = Shared<[BNReadChatPreview]>([])
    let chat = BastionID.make()
    let workspace = BastionID.make()
    let created: UInt64 = 1_798_000_000_000
    let text = "Updated **Calendar** to handle leap years."

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make(), project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.kind = .git
                $0.name = "Schedule"; $0.createdMs = created - 10_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Calendar"
                $0.state = .ready; $0.createdMs = created - 5_000
            }]
            state.chats = [.with {
                $0.chatID = chat; $0.workspaceID = workspace; $0.agent = "claude"
                $0.title = "View dates"; $0.createdMs = created; $0.lastSeq = 11
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .readChatPreview(let request) = command.body else { return nil }
        reads.change { $0.append(request) }
        if let change = beforeReply.value { DispatchQueue.main.async { change() } }
        switch response.value {
        case .refused: return a35Error(.failedPrecondition, "Private diagnostic")
        case .empty: return .chatPreview(.with { $0.target = request })
        case .line, .unsafe:
            return .chatPreview(.with {
                $0.target = request; $0.replySeq = 9
                $0.line = response.value == .line ? text : "Visit https://example.invalid"
            })
        }
    }
}

@MainActor private struct A3869Scene {
    let source: A3869Source
    let app: AppModel
    let board: DashboardController
    var link: AgentsLink { AgentsLink.of(board.model) }

    func node(_ item: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "dashboard.agents." + item { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func label(_ item: String) -> String {
        guard let node = node(item) else { return "" }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?() ?? ""
    }

    func press() async throws {
        try await a923Until("verified preview control") {
            guard let agent = AgentsData.agent(source.chat, in: board.model.state),
                  let target = AgentsRecentTarget(agent, in: board.model, link: link) else { return false }
            return target.current(agent, in: board.model, link: link) != nil && node("reply.check")?.isAccessibilityEnabled?() == true
        }
        try #require(node("reply.check")?.accessibilityPerformPress?() == true)
    }
}

@MainActor private func a3869Scene(_ run: @MainActor (A3869Scene) async throws -> Void) async throws {
    let appKit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = appKit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(set, with: NSNumber(value: before), with: key) }
    let source = A3869Source()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live calendar") { app.work.hosts().first?.work.chats.first?.chatID == source.chat }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        dock.controller.window?.setContentSize(NSSize(width: 1120, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: false)
        board.model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let scene = A3869Scene(source: source, app: app, board: board)
        try await a923Until("preview alongside recent calls") {
            scene.node("reply.check") != nil && scene.node("recent.check") != nil
        }
        #expect(source.reads.value.isEmpty)
        try await run(scene)
    }
}

@MainActor @Test func a3869_oneExplicitReadShowsPlainTextWithoutWatchingOrChangingTheChat() async throws {
    try await a3869Scene { scene in
        let host = scene.source, chat = scene.app.chat
        let shown = chat.shown, subscriptions = chat.followedChats, slots = Set(chat.slots.keys)
        let check = try #require(scene.node("reply.check")?.accessibilityFrame?())
        let tools = try #require(scene.node("recent.check")?.accessibilityFrame?())
        #expect(check.width > 0 && tools.width > 0 && !check.intersects(tools))
        try await scene.press()
        try await a923Until("literal recorded line") { scene.label("reply.line") == host.text }
        let read = try #require(host.reads.value.first)
        #expect(read.chatID == host.chat && read.workspaceID == host.workspace)
        #expect(read.chatCreatedMs == host.created && read.throughSeq == 11)
        #expect(scene.node("recent.check") == nil && scene.node("reply.check") == nil)
        let view = scene.board.view
        #expect(view.bounds.width < DashboardAgentsMetrics.sideFrom)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3869-reply.png")
        try #require(scene.node("reply.dismiss")?.accessibilityPerformPress?() == true)
        try await a923Until("back to choices") { scene.node("recent.check") != nil && scene.node("reply.line") == nil }
        #expect(host.reads.value.count == 1)
        #expect(chat.shown == shown && chat.followedChats == subscriptions && Set(chat.slots.keys) == slots)
        #expect(chat.heldState(ofChat: host.chat, onHost: "rec-box") == nil)
    }
}

@MainActor @Test func a3869_rejectionAndUnsafeContentNeedExplicitRetryAndEmptyIsDistinct() async throws {
    try await a3869Scene { scene in
        let host = scene.source
        for (index, response) in [A3869Source.Response.refused, .unsafe].enumerated() {
            host.response.value = response
            try await scene.press()
            try await a923Until("safe failure with retry") {
                host.reads.value.count == index + 1 && scene.label("reply.failure") == "This Mac could not verify the recorded reply."
                    && scene.node("reply.check")?.accessibilityLabel?() == "Retry reply preview"
            }
            #expect(scene.node("reply.line") == nil && scene.node("reply.empty") == nil)
        }
        host.response.value = .empty
        try await scene.press()
        try await a923Until("no recorded reply") { scene.node("reply.empty") != nil }
        #expect(scene.node("reply.line") == nil && scene.node("reply.failure") == nil)
        #expect(host.reads.value.count == 3)
    }
}

@MainActor @Test func a3869_coverCursorAndIncomingApprovalInvalidateTheRead() async throws {
    try await a3869Scene { scene in
        let model = scene.board.model
        let agent = try #require(AgentsData.agent(scene.source.chat, in: model.state))
        let old = try #require(AgentsRecentTarget(agent, in: model, link: scene.link))
        let window = try #require(scene.board.view.window)
        let content = try #require(window.contentView)
        let cover = try #require(scene.link.accessCover)
        let overlay = NSView(frame: content.bounds)
        let button = try #require(scene.node("reply.check"))
        content.addSubview(overlay)
        defer { overlay.removeFromSuperview() }
        _ = button.accessibilityPerformPress?()
        cover.look()
        try await a923Until("hidden while covered") { cover.covered && scene.node("reply.check") == nil }
        overlay.removeFromSuperview()
        cover.look()
        #expect(scene.source.reads.value.isEmpty)
        try await scene.press()
        try await a923Until("reply to retire") { scene.node("reply.line") != nil }
        let app = scene.app
        app.hosts[agent.hostID]?.work.chats[0].lastSeq += 1
        app.work.objectWillChange.send()
        #expect(old.current(agent, in: model, link: scene.link) == nil)
        try await a923Until("old reply cleared") { scene.node("reply.line") == nil && scene.node("reply.check") != nil }
        let text = NSTextView(frame: .zero)
        scene.board.view.addSubview(text)
        defer { text.removeFromSuperview() }
        try #require(window.makeFirstResponder(text))
        scene.source.beforeReply.value = { [weak app] in
            app?.hosts[agent.hostID]?.work.chats[0].pendingApprovals = 1
            app?.work.objectWillChange.send()
        }
        try await scene.press()
        try await a923Until("approval takes priority") {
            app.hosts[agent.hostID]?.work.chats.first?.pendingApprovals == 1 && scene.node("reply.check") == nil
        }
        #expect(scene.node("reply.line") == nil && scene.node("reply.failure") == nil)
        #expect(window.firstResponder === text && scene.source.reads.value.count == 2)
    }
}
