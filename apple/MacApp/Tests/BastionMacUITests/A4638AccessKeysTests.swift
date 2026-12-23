import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct AccessKeysScene {
    let dock: FixtureDock
    let board: DashboardController
    let window: NSWindow

    func control(_ suffix: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "dashboard.agents." + suffix || item.accessibilityLabel?() == suffix { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ suffix: String) async throws {
        try await a923Until("enabled \(suffix)") { control(suffix)?.isAccessibilityEnabled?() == true }
        try #require(control(suffix)?.accessibilityPerformPress?() == true)
    }

    func send(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws {
        let text = code == escapeKey ? "\u{1b}" : "\r"
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: repeating, keyCode: code)
        window.sendEvent(try #require(event))
    }

    func focusAfterBack(_ suffix: String) async throws {
        try await press(suffix)
        try await a923Until("the inspector opens and takes keyboard focus") {
            control("calls.output") != nil && control("call.0")?.isAccessibilityFocused?() == true
        }
        try send(escapeKey)
        try await a923Until("focus returned to \(suffix)") {
            control("calls.back") == nil && control(suffix)?.isAccessibilityFocused?() == true
        }
    }

    func collapsed() async throws {
        try await a923Until("closed profile owns focus") {
            control("access.tool.0") == nil && control("access.profile")?.isAccessibilityFocused?() == true
        }
        #expect(control("called.tool.0") != nil)
        #expect(control("calls.back") == nil)
    }
}

@MainActor private func a4638Visit(_ test: @MainActor (AccessKeysScene) async throws -> Void) async throws {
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
        report.tools = [.with {
            $0.key = "builtin:claude:Read"
            $0.name = "Read"
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.state = .on
            $0.offered = true
        }]
        return .chatTools(report)
    }
    let connection = try await a923Connect(wire)
    do {
        try await a2206Layout(.notion) {
            let box = A959States()
            let (dock, board) = try a959Window(box)
            let window = try #require(dock.dock.controller.window)
            let scene = AccessKeysScene(dock: dock, board: board, window: window)
            let call = BNItem.with {
                $0.itemID = "read"
                $0.kind = .toolCall
                $0.toolKind = .read
                $0.name = "Read"
                $0.status = .completed
                $0.output = "Loaded result"
            }
            box.states["c-ask"]?.entries.append(ChatEntry(id: call.itemID, turnID: "turn", tsMs: a959NowMs, body: .item(call)))
            dock.chat.connection = { _ in connection }
            window.setContentSize(NSSize(width: 1120, height: 2360))
            board.model.page = .agents
            board.model.refresh()
            let link = AgentsLink.of(board.model)
            link.pin("c-ask")
            board.model.needsYou.send = { _, _, done in Issue.record("Unexpected approval"); done(nil) }
            board.model.openChat = { _ in Issue.record("Unexpected chat activation") }
            try await a923Until("verified Notion agent") {
                dock.root.layoutSubtreeIfNeeded()
                guard let agent = AgentsData.agent("c-ask", in: board.model.state),
                      let target = AgentsAccessTarget(agent, in: board.model, link: link) else { return false }
                return target.current(in: board.model, link: link) === connection
            }
            try await scene.press("Check tool access")
            try await test(scene)
            #expect(await wire.commands.count == 1)
        }
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a4638_backThenEscapeClosesOnlyTheProfileAndRestoresItsButton() async throws {
    try await a4638Visit { scene in
        try await scene.focusAfterBack("access.tool.0")
        #expect(scene.board.view.bounds.width < DashboardAgentsMetrics.sideFrom)
        for code in [returnKeyCode, escapeKey] {
            try scene.send(code, .shift)
            #expect(scene.control("access.tool.0")?.isAccessibilityFocused?() == true)
            try scene.send(code, repeating: true)
            #expect(scene.control("access.tool.0")?.isAccessibilityFocused?() == true)
        }
        try scene.send(escapeKey)
        try await scene.collapsed()
        try scene.send(escapeKey)
        #expect(scene.control("access.tool.0") == nil)
        try scene.send(returnKeyCode, .shift)
        #expect(scene.control("access.tool.0") == nil)
        try scene.send(returnKeyCode, repeating: true)
        #expect(scene.control("access.tool.0") == nil)
        try scene.send(returnKeyCode)
        try await a923Until("Return reopened the profile") { scene.control("access.tool.0") != nil }
        try scene.send(escapeKey)
        try await scene.collapsed()
        try await scene.press("access.profile")
        try await scene.focusAfterBack("called.tool.0")
        try scene.send(escapeKey)
        #expect(scene.control("access.tool.0") != nil)
        #expect(scene.control("access.profile")?.isAccessibilityFocused?() != true)
        let editor = NSTextView(frame: .zero)
        scene.dock.root.addSubview(editor)
        defer { editor.removeFromSuperview() }
        try #require(scene.window.makeFirstResponder(editor))
        try scene.send(returnKeyCode)
        #expect(scene.window.firstResponder === editor)
        #expect(scene.control("calls.back") == nil)
        #expect(scene.control("access.tool.0") != nil)
    }
}

@MainActor @Test func a4638_coveredHiddenAndStaleControlsCannotCollapseOrOpenCalls() async throws {
    try await a4638Visit { scene in
        try await scene.focusAfterBack("access.tool.0")
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        #expect(PageCover.isCovered(scene.board.view))
        try scene.send(escapeKey)
        cover.removeFromSuperview()
        let model = scene.board.model
        let link = AgentsLink.of(model)
        link.accessCover?.look()
        model.needsYou.windowHidden = true
        try scene.send(escapeKey)
        model.needsYou.windowHidden = false
        let ready = scene.dock.chat.isReady
        scene.dock.chat.isReady = { _ in false }
        try scene.send(escapeKey)
        try scene.send(returnKeyCode)
        scene.dock.chat.isReady = ready
        #expect(scene.control("access.tool.0") != nil)
        #expect(scene.control("access.profile")?.isAccessibilityFocused?() != true)
        let agent = try #require(AgentsData.agent("c-ask", in: model.state))
        let project = try #require(agent.project)
        link.focus(project.id)
        link.focus(nil)
        try scene.send(escapeKey)
        try await a923Until("a fresh profile is required after filter changes") {
            scene.control("Check tool access")?.isAccessibilityEnabled?() == true && scene.control("access.profile") == nil
        }
        #expect(scene.control("calls.back") == nil)
    }
}
