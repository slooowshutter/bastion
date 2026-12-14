import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct ToolReturnScene {
    let dock: FixtureDock
    let dashboard: DashboardController
    let box: A959States
    let wire: A923Host
    var link: AgentsLink { AgentsLink.of(dashboard.model) }

    func node(_ word: String) -> AnyObject? {
        dashboard.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [dashboard.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "dashboard.agents." + word || node.accessibilityLabel?() == word {
                return node
            }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ word: String) async throws {
        try await a923Until("enabled \(word)") { self.node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }

    func awaitFocus(_ word: String) async throws {
        try await a923Until("focus on \(word)") {
            self.node("calls.back") == nil && self.node(word)?.isAccessibilityFocused?() == true
        }
    }
}

@MainActor private func withToolReturn(_ body: @MainActor (ToolReturnScene) async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: key) }
    let wire = A923Host()
    await wire.set { command in
        guard case .listChatTools(let request)? = command.body, request.chatID == "c-ask" else {
            Issue.record("Unexpected command")
            return nil
        }
        var report = BNChatTools()
        report.chatID = request.chatID
        report.builtinKnown = true
        report.tools = ["Read", "Grep", "Edit"].map { name in
            .with {
                $0.key = "builtin:claude:\(name)"
                $0.name = name
                $0.origin = .builtIn
                $0.scope = .workspace
                $0.state = .on
                $0.offered = true
            }
        }
        return .chatTools(report)
    }
    let connection = try await a923Connect(wire)
    do {
        try await a2206Layout(.classic) {
            let box = A959States()
            let (dock, board) = try a959Window(box)
            let scene = ToolReturnScene(dock: dock, dashboard: board, box: box, wire: wire)
            let call = BNItem.with {
                $0.itemID = "found"
                $0.kind = .toolCall
                $0.toolKind = .read
                $0.name = "Grep"
                $0.status = .completed
                $0.output = "Result found"
            }
            box.states["c-ask"]?.entries.append(ChatEntry(id: call.itemID, turnID: "turn", tsMs: a959NowMs, body: .item(call)))
            dock.chat.connection = { _ in connection }
            dock.dock.controller.window?.setContentSize(NSSize(width: 1120, height: 2360))
            board.model.page = .agents
            board.model.refresh()
            scene.link.pin("c-ask")
            board.model.needsYou.send = { _, _, done in Issue.record("Unexpected approval"); done(nil) }
            board.model.openChat = { _ in Issue.record("Unexpected navigation") }
            try await a923Until("verified Classic agent") {
                dock.root.layoutSubtreeIfNeeded()
                guard let agent = AgentsData.agent("c-ask", in: board.model.state),
                      let target = AgentsAccessTarget(agent, in: board.model, link: scene.link) else { return false }
                return target.current(in: board.model, link: scene.link) === connection
            }
            try await scene.press("Check tool access")
            try await scene.press("access.tool.1")
            try await a923Until("the selected tool's call") { scene.node("calls.output") != nil }
            try await body(scene)
        }
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a4029_escapeBackAndKeyboardStayWithTheInspectedTool() async throws {
    try await withToolReturn { scene in
        let window = try #require(scene.dock.dock.controller.window)
        window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
        try await scene.awaitFocus("access.tool.1")
        #expect(scene.node("access.tool.1")?.accessibilityLabel?() == "Grep, Built-in, Available")
        window.sendEvent(try #require(keyEvent("\r", code: returnKeyCode)))
        try await a923Until("Return reopened Grep") { scene.node("calls.output") != nil }
        try await scene.press("calls.back")
        try await scene.awaitFocus("access.tool.1")
        try await scene.press("access.tool.0")
        try await scene.press("calls.back")
        try await scene.awaitFocus("access.tool.0")
        #expect(scene.node("calls.output") == nil)
        #expect(await scene.wire.commands.count == 1)
    }
}

@MainActor @Test func a4029_aLostTranscriptCannotQueueFocusForItsReplacement() async throws {
    try await withToolReturn { scene in
        let state = try #require(scene.box.states["c-ask"])
        scene.box.states["c-ask"] = nil
        scene.link.objectWillChange.send()
        try await a923Until("unavailable tool replaces inspector") {
            scene.node("calls.back") == nil && scene.node("access.tool.1")?.isAccessibilityEnabled?() == false
        }
        scene.box.states["c-ask"] = state
        scene.link.objectWillChange.send()
        try await a923Until("tool returns without a new check") {
            scene.node("access.tool.1")?.isAccessibilityEnabled?() == true
        }
        #expect(scene.node("access.tool.1")?.isAccessibilityFocused?() != true)
        #expect(scene.node("calls.output") == nil)
        #expect(await scene.wire.commands.count == 1)
    }
}

@MainActor @Test func a4029_leavingDuringBackDoesNotReplayFocusOrReadAnotherProfile() async throws {
    try await withToolReturn { scene in
        try await scene.press("calls.back")
        scene.link.pin("c-wait")
        scene.link.pin("c-ask")
        try await a923Until("explicit check required for fresh visit") {
            scene.node("Check tool access") != nil && scene.node("access.tool.1") == nil
        }
        #expect(scene.node("calls.output") == nil)
        #expect(await scene.wire.commands.count == 1)
        try await scene.press("Check tool access")
        try await a923Until("new profile") { scene.node("access.tool.1") != nil }
        #expect(scene.node("access.tool.1")?.isAccessibilityFocused?() != true)
        #expect(await scene.wire.commands.count == 2)
    }
}
