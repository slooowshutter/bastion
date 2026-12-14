import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3705Entry(_ id: String, _ name: String, redacted: Bool = false) -> ChatEntry {
    let item = BNItem.with {
        $0.itemID = id
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.status = .completed
        $0.name = name
        $0.title = "Scores.swift"
        $0.inputJson = #"{"file_path":"Scores.swift"}"#
        $0.output = "Result \(id)"
        $0.redacted = redacted
    }
    return ChatEntry(id: id, turnID: "t1", tsMs: a959NowMs, body: .item(item))
}

private func a3705Reply() -> BNCommandResult.OneOf_Result {
    var reply = BNChatTools()
    reply.chatID = "c-ask"
    reply.builtinKnown = true
    reply.tools = ["Read", "Grep", "Edit", "Glob"].map { name in
        BNToolEntry.with {
            $0.key = "builtin:claude:\(name)"
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.name = name
            $0.state = name == "Glob" ? .off : .on
            $0.offered = true
        }
    }
    return .chatTools(reply)
}

@MainActor private final class A3705Scene {
    let box = A959States()
    let dock: FixtureDock
    let dashboard: DashboardController
    let wire: A923Host
    let connection: Connection
    var model: DashboardModel { dashboard.model }
    var link: AgentsLink { AgentsLink.of(model) }

    init(_ host: A923Host, _ connection: Connection) throws {
        wire = host
        self.connection = connection
        (dock, dashboard) = try a959Window(box)
        dock.chat.connection = { _ in connection }
        box.states["c-ask"]?.entries += [
            a3705Entry("older", "Read"), a3705Entry("newer", "Read"),
            a3705Entry("other", "Grep"), a3705Entry("hidden", "Read", redacted: true)
        ]
        model.page = .agents
        model.refresh()
        link.pin("c-ask")
        link.clock = { [box] in box.uptime }
        model.needsYou.send = { _, _, done in Issue.record("Unexpected approval"); done(nil) }
        model.openChat = { _ in Issue.record("Unexpected navigation") }
        dock.root.layoutSubtreeIfNeeded()
    }

    func resize(wide: Bool) async throws {
        // The dashboard must still be inside its actual dock for the cover
        // checks on button presses. Maximize its group, then restore it.
        let group = try #require(dock.view.model.group(holding: DashboardController.panelID)).id
        dock.dock.controller.window?.setContentSize(NSSize(width: wide ? 1512 : 1120, height: 2360))
        dock.view.change { if wide { $0.maximize(group) } else { $0.restore() } }
        try await a923Until("a settled dashboard width") {
            self.dock.root.layoutSubtreeIfNeeded()
            return (self.dashboard.view.bounds.width >= DashboardAgentsMetrics.sideFrom) == wide
        }
    }

    func node(_ word: String) -> AnyObject? {
        dashboard.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [dashboard.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            let value: (() -> Any?)? = node.accessibilityValue
            if node.accessibilityIdentifier?() == "dashboard.agents." + word ||
                node.accessibilityLabel?() == word || value?() as? String == word { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func value(_ word: String) -> String? {
        guard let node = node(word) else { return nil }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?()
    }

    func press(_ word: String) async throws {
        try await a923Until("enabled \(word)") { self.node(word)?.isAccessibilityEnabled?() == true }
        try #require(node(word)?.accessibilityPerformPress?() == true)
    }

    func read() async throws {
        try await a923Until("an active uncovered connection") {
            self.dock.root.layoutSubtreeIfNeeded()
            guard let agent = AgentsData.agent("c-ask", in: self.model.state),
                  let target = AgentsAccessTarget(agent, in: self.model, link: self.link) else { return false }
            return target.current(in: self.model, link: self.link) === self.connection
        }
        try await press("Check tool access")
        do {
            try await a923Until("verified tool access") { self.node("access.summary") != nil }
            try await a923Until("the first named tool in the diagram") { self.node("access.tool.0") != nil }
        } catch {
            let view = dashboard.view
            var nodes = [node("access")].compactMap { $0 }
            var seen = Set<ObjectIdentifier>()
            var lines: [String] = []
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                let value: (() -> Any?)? = element.accessibilityValue
                let id = element.accessibilityIdentifier?() ?? ""
                let label = element.accessibilityLabel?() ?? ""
                lines.append("\(id) | \(label) | \(value?() as? String ?? "")")
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            Attachment.record(Data(lines.joined(separator: "\n").utf8), named: "a3705-access.txt")
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3705-missing-tool.png")
            throw error
        }
    }

    var requests: [String] {
        get async {
            await wire.commands.map {
                if case .listChatTools(let request)? = $0.command.body { return request.chatID }
                return "unexpected"
            }
        }
    }
}

@MainActor private func a3705WithScene(_ body: @MainActor (A3705Scene) async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let wire = A923Host()
    await wire.set { _ in a3705Reply() }
    let connection = try await a923Connect(wire)
    do {
        let scene = try A3705Scene(wire, connection)
        try await body(scene)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a3705_accessUsesExactCallsAndKeepsApprovalsInertAcrossLayouts() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            try await a3705WithScene { scene in
                let style = scene.model.style
                let preview = style.beginPreview()
                defer { style.endPreview(preview) }
                style.preview(.preset, value: layout == .classic ? "graphite" : "notion", id: preview)
                let selection = scene.dock.work.selected
                #expect(await scene.requests.isEmpty)
                for wide in [true, false] {
                    try await scene.resize(wide: wide)
                    try await scene.read()
                    #expect(scene.node("access.tool.0")?.accessibilityLabel?() == "Read, Built-in, Available")
                    #expect(scene.value("access.tool.0")?.contains("2 loaded calls") == true)
                    #expect(scene.value("access.tool.totals") == "3 loaded calls · 0 running")
                    #expect(scene.value("access.tool.2") == "No loaded calls")
                    #expect(scene.node("access.tool.3")?.isAccessibilityEnabled?() == false)
                    let view = scene.dashboard.view
                    Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1),
                                      named: "a3705-\(layout.rawValue)-\(wide ? "wide" : "compact").png")
                    let place = CGRect(x: 0, y: 0, width: 100, height: 100)
                    scene.link.saw(place, in: place)
                    scene.box.advance(scene.link.armDelay + 1)
                    try #require(scene.link.arming.isArmed)
                    try await scene.press("access.tool.0")
                    try await a923Until("newest matching call") { scene.value("calls.output") == "Result newer" }
                    #expect(!scene.link.arming.isArmed && scene.node("call.2") == nil)
                    #expect(scene.value("calls.input")?.contains("Scores.swift") == true)
                    let next = try #require(AgentsToolCall.destination(.downArrow, current: 0, count: 2))
                    try await scene.press("call.\(next)")
                    try await a923Until("previous matching call") { scene.value("calls.output") == "Result older" }
                    try await scene.press("calls.back")
                    try await scene.press("access.tool.2")
                    try await a923Until("an explicitly empty tool") {
                        scene.node("No calls for this tool in the loaded history.") != nil && scene.node("calls.input") == nil
                    }
                    try await scene.press("calls.back")
                    try await scene.press("Hide tool access")
                    try await a923Until("closed map") { scene.node("access.tool.2") == nil && scene.node("calls.back") == nil }
                }
                #expect(scene.dock.work.selected == selection && scene.link.pinned == "c-ask")
                #expect(await scene.requests == ["c-ask", "c-ask"])
            }
        }
    }
}

@MainActor @Test func a3705_missingWatchAmbiguousAgentAndReplacedSessionNeverOpenCalls() async throws {
    try await a3705WithScene { scene in
        let state = scene.box.states.removeValue(forKey: "c-ask")
        try await scene.read()
        #expect(scene.value("access.tool.0") == "Loaded calls unknown")
        #expect(scene.node("access.tool.0")?.isAccessibilityEnabled?() == false)
        scene.box.states["c-ask"] = state
        scene.link.objectWillChange.send()
        try await scene.press("access.tool.0")
        try await a923Until("held call") { scene.value("calls.output") == "Result newer" }
        var hosts = scene.dock.chat.hosts()
        let agent = BNAgent.with { $0.kind = .claude; $0.agentID = "claude" }
        hosts[0].work.agents = [agent, agent]
        scene.dock.chat.hosts = { [hosts] in hosts }
        scene.link.objectWillChange.send()
        try await a923Until("previous profile retired") { scene.node("calls.back") == nil && scene.node("access.tool.0") == nil }
        try await scene.read()
        #expect(scene.value("access.tool.0") == "Loaded calls unknown")
        #expect(scene.node("access.tool.0")?.isAccessibilityEnabled?() == false)
        scene.box.states["c-ask"]?.chat.nativeSessionID = "new-session"
        scene.link.objectWillChange.send()
        try await a923Until("replacement rejected") { scene.node("access.tool.0") == nil && scene.node("calls.back") == nil }
        #expect(await scene.requests == ["c-ask", "c-ask"])
    }
}

@MainActor @Test func a3705_refreshAndVisitRetireDetailAndReconnectionInvalidatesStaleControls() async throws {
    try await a3705WithScene { scene in
        try await scene.read()
        try await scene.press("access.tool.1")
        try await a923Until("the other same-title tool") { scene.value("calls.output") == "Result other" }
        try await scene.press("Refresh tool access")
        try await a923Until("a fresh map") { scene.node("access.tool.0") != nil && scene.node("calls.back") == nil }
        try await scene.press("access.tool.0")
        try await a923Until("the selected tool") { scene.value("calls.output") == "Result newer" }
        scene.link.pin("c-wait")
        scene.link.pin("c-ask")
        try await a923Until("a new visit") { scene.node("access.tool.0") == nil && scene.node("calls.back") == nil }
        try await scene.read()
        let generation = try #require(await scene.connection.chatActionGeneration)
        await scene.wire.cut(1)
        try await a923Until("replacement connection") {
            guard let next = await scene.connection.chatActionGeneration else { return false }
            return next != generation
        }
        try await scene.press("access.tool.0")
        try await a923Until("a new read is required") {
            scene.node("Check tool access")?.isAccessibilityEnabled?() == true && scene.node("calls.back") == nil
        }
        #expect(await scene.requests == ["c-ask", "c-ask", "c-ask"])
    }
}
