import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func tool89(_ id: String, _ name: String, _ status: BNToolStatus = .completed) -> ChatEntry {
    let item = BNItem.with {
        $0.itemID = id; $0.name = name; $0.status = status
        $0.kind = .toolCall; $0.toolKind = .read; $0.title = "Same title"
        $0.output = "Result \(id)"
    }
    return ChatEntry(id: id, turnID: "t1", tsMs: a959NowMs, body: .item(item))
}

private func access89(duplicate: Bool = false) -> BNCommandResult.OneOf_Result {
    var report = BNChatTools()
    report.chatID = "c-ask"
    report.builtinKnown = true
    let names = ["Read", "Grep", "Edit", "Glob"] + (duplicate ? ["Read"] : [])
    report.tools = names.map { name in
        .with {
            $0.key = "builtin:claude:\(name)"; $0.name = name
            $0.origin = .builtIn; $0.scope = .workspace
            $0.state = .on; $0.offered = name != "Glob"
        }
    }
    return .chatTools(report)
}

@MainActor private struct Scene89 {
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

    func value(_ word: String) -> String? {
        guard let item = node(word) else { return nil }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?()
    }

    func press(_ word: String) async throws {
        try await a923Until("enabled \(word)") { self.node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }
}

@MainActor private func withScene89(_ body: @MainActor (Scene89) async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: key) }
    let wire = A923Host()
    await wire.set { _ in access89() }
    let connection = try await a923Connect(wire)
    do {
        try await a2206Layout(.notion) {
            let box = A959States()
            let (dock, board) = try a959Window(box)
            let scene = Scene89(dock: dock, dashboard: board, box: box, wire: wire)
            dock.chat.connection = { _ in connection }
            dock.dock.controller.window?.setContentSize(NSSize(width: 1120, height: 2360))
            board.model.page = .agents
            board.model.refresh()
            scene.link.pin("c-ask")
            board.model.needsYou.send = { _, _, done in Issue.record("Unexpected approval"); done(nil) }
            board.model.openChat = { _ in Issue.record("Unexpected navigation") }
            try await a923Until("the live Notion profile") {
                dock.root.layoutSubtreeIfNeeded()
                guard let agent = AgentsData.agent("c-ask", in: board.model.state),
                      let target = AgentsAccessTarget(agent, in: board.model, link: scene.link) else { return false }
                return target.current(in: board.model, link: scene.link) === connection
            }
            try await body(scene)
        }
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a3989_chipsRespectLoadedCallsAndCurrentAccessAtNarrowWidths() async throws {
    try await withScene89 { scene in
        scene.box.states["c-ask"]?.entries += [
            tool89("older", "Read"), tool89("newer", "Read"),
            tool89("other", "Grep", .running), tool89("unknown", "read"), tool89("off", "Glob", .failed)
        ]
        scene.link.objectWillChange.send()
        try await scene.press("Check tool access")
        try await a923Until("a chip for every matched tool") { scene.node("called.tool.3") != nil }
        #expect(scene.node("called.tool.0")?.accessibilityLabel?() == "Read, Built-in, Available")
        #expect(scene.value("called.tool.0")?.contains("2 loaded calls") == true)
        #expect(scene.value("called.tool.1")?.contains("Running") == true)
        #expect(scene.node("called.tool.2") == nil && scene.value("access.tool.2") == "No loaded calls")
        #expect(scene.node("called.tool.3")?.isAccessibilityEnabled?() == false)
        #expect(scene.value("called.tool.3")?.contains("Failed") == true)
        #expect(scene.value("access.tool.totals") == "5 loaded calls · 1 running")
        #expect(scene.value("access.tool.unmatched")?.contains("1 loaded call") == true)
        try await scene.press("access.profile")
        try await a923Until("only historical chips remain") {
            scene.node("access.tool.0") == nil && scene.node("called.tool.0") != nil
        }
        let view = scene.dashboard.view
        #expect(view.bounds.width < DashboardAgentsMetrics.sideFrom)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3989-notion.png")
        try await scene.press("called.tool.0")
        try await a923Until("only the chosen tool’s newest call") { scene.value("calls.output") == "Result newer" }
        #expect(scene.node("call.2") == nil)
        let window = try #require(scene.dock.dock.controller.window)
        window.sendEvent(try #require(keyEvent("\u{1b}", code: escapeKey)))
        try await a923Until("Escape closes the loaded call") {
            scene.node("calls.back") == nil && scene.node("called.tool.0") != nil
        }
        try await a923Until("Escape returns focus to the chip") {
            scene.node("called.tool.0")?.isAccessibilityFocused?() == true
        }
        #expect(scene.node("access.tool.0") == nil)
        window.sendEvent(try #require(keyEvent("\r", code: returnKeyCode)))
        try await a923Until("Return reopens that chip") { scene.value("calls.output") == "Result newer" }
        try await scene.press("calls.back")
        try await scene.press("access.profile")
        try await a923Until("the full profile returns") { scene.node("access.tool.2") != nil }
        #expect(await scene.wire.commands.count == 1)
    }
}

@MainActor @Test func a3989_unknownAndAmbiguousHistoryAreDifferentFromAnEmptyTranscript() async throws {
    try await withScene89 { scene in
        let saved = try #require(scene.box.states["c-ask"])
        scene.box.states["c-ask"] = nil
        scene.link.objectWillChange.send()
        try await scene.press("Check tool access")
        try await a923Until("missing watch") { scene.value("access.tool.totals") == "Loaded calls unknown" }
        #expect(scene.node("called.tool.0") == nil && scene.node("access.tool.0")?.isAccessibilityEnabled?() == false)
        scene.box.states["c-ask"] = saved
        scene.link.objectWillChange.send()
        try await a923Until("no loaded calls") { scene.value("access.tool.totals") == "0 loaded calls · 0 running" }
        #expect(scene.node("called.tool.0") == nil && scene.node("access.tool.0")?.isAccessibilityEnabled?() == true)
        scene.box.states["c-ask"]?.entries.append(tool89("read", "Read"))
        scene.link.objectWillChange.send()
        try await a923Until("one matched call") { scene.node("called.tool.0") != nil }
        await scene.wire.set { _ in access89(duplicate: true) }
        try await scene.press("Refresh tool access")
        try await a923Until("duplicate profile entries cannot explain a call") {
            scene.node("called.tool.0") == nil && scene.value("access.tool.unmatched")?.contains("1 loaded call") == true
        }
        #expect(scene.node("access.tool.0")?.isAccessibilityEnabled?() == false)
        #expect(await scene.wire.commands.count == 2)
    }
}

@MainActor @Test func a3989_replacingTheSelectionRetiresChipActions() async throws {
    try await withScene89 { scene in
        scene.box.states["c-ask"]?.entries.append(tool89("read", "Read"))
        scene.link.objectWillChange.send()
        try await scene.press("Check tool access")
        try await a923Until("one matched call") { scene.node("called.tool.0") != nil }
        try await scene.press("called.tool.0")
        scene.link.pin("c-wait")
        scene.link.pin("c-ask")
        try await a923Until("a fresh visit requires an explicit check") {
            scene.node("Check tool access") != nil && scene.node("called.tool.0") == nil
        }
        #expect(scene.node("calls.output") == nil && scene.node("calls.back") == nil)
        #expect(await scene.wire.commands.count == 1)
    }
}
