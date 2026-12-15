import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4161_checkedInspectorUsesTheSelectedToolAndClearsItOnBack() async throws {
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }

    let wire = A923Host()
    await wire.set { command in
        guard case .listChatTools(let request)? = command.body, request.chatID == "c-ask" else {
            Issue.record("Unexpected command")
            return nil
        }
        var report = BNChatTools()
        report.chatID = request.chatID
        report.builtinKnown = true
        report.tools = ["Read", "Edit"].map { name in
            var tool = BNToolEntry()
            tool.name = name
            tool.key = "builtin:claude:\(name)"
            tool.origin = .builtIn
            tool.scope = .workspace
            tool.state = .on
            tool.offered = true
            return tool
        }
        return .chatTools(report)
    }
    let connection = try await a923Connect(wire)
    do {
        try await a2206Layout(.classic) {
            let box = A959States()
            let (dock, board) = try a959Window(box)
            var item = BNItem()
            item.itemID = "file"
            item.kind = .toolCall
            item.name = "Read"
            item.title = "Edit"
            item.toolKind = .read
            item.status = .completed
            box.states["c-ask"]?.entries.append(ChatEntry(id: item.itemID, turnID: "turn", tsMs: a959NowMs, body: .item(item)))
            dock.chat.connection = { _ in connection }
            dock.dock.controller.window?.setContentSize(NSSize(width: 1120, height: 2360))
            board.model.page = .agents
            board.model.refresh()
            AgentsLink.of(board.model).pin("c-ask")

            @MainActor func node(_ word: String) -> AnyObject? {
                dock.root.layoutSubtreeIfNeeded()
                var nodes: [AnyObject] = [board.view]
                var seen = Set<ObjectIdentifier>()
                while let entry = nodes.popLast() {
                    guard seen.insert(ObjectIdentifier(entry)).inserted else { continue }
                    if entry.accessibilityIdentifier?() == "dashboard.agents." + word || entry.accessibilityLabel?() == word {
                        return entry
                    }
                    nodes += ((entry.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            @MainActor func press(_ word: String) async throws {
                try await a923Until("enabled \(word)") { node(word)?.isAccessibilityEnabled?() == true }
                try #require(node(word)?.accessibilityPerformPress?() == true)
            }
            @MainActor func activity() -> String? {
                guard let text = node("calls.activity") else { return nil }
                let value: (() -> Any?)? = text.accessibilityValue
                return value?() as? String ?? text.accessibilityLabel?()
            }

            try await press("Check tool access")
            try await press("access.tool.0")
            try await a923Until("only the checked file reader") {
                activity() == "Built-in · Available · File read requests" && node("calls.input") != nil
            }
            try await press("calls.back")
            try await a923Until("removed the previous activity") { activity() == nil }
            try await press("access.tool.1")
            try await a923Until("the unused tool only shows access") { activity() == "Built-in · Available" }
            #expect(node("calls.input") == nil)
            #expect(await wire.commands.count == 1)
            #expect(dock.dock.controller.window?.isVisible != true)
        }
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}
