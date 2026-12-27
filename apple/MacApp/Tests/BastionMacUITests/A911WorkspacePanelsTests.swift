import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test(arguments: [false, true])
func a911_blankWorkspaceKeepsItsPanelsUntilTheFirstMessage(lateSetup: Bool) async throws {
    let saved = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    defer { AppearanceSettings.current = saved }
    try await a4530App { app, peer, setting, _ in
        let host = try #require(app.host as? DockAppHost)
        let window = try #require(host.window)
        window.setContentSize(NSSize(width: 1490, height: 900))
        let dock = host.dockView
        let space = BNWorkspace.with {
            $0.projectID = setting.scope.ref.projectID
            $0.workspaceID = BastionID.make()
            $0.name = "Astana"; $0.branch = "astana"; $0.createdMs = 50; $0.state = .creating
        }
        let setup = BNTerminalInfo.with {
            $0.workspaceID = space.workspaceID; $0.terminalID = BastionID.make(); $0.name = "Setup"
            $0.state = .running; $0.createdMs = 55; $0.epoch = 1; $0.cols = 80; $0.rows = 24
        }
        let first = BNChat.with {
            $0.workspaceID = space.workspaceID; $0.chatID = BastionID.make(); $0.createdMs = 60
            $0.agent = "claude"; $0.account = "a"; $0.state = .exited
        }
        await peer.set { command in
            switch command.body {
            case .createWorkspace: .workspace(space)
            case .createChat: .chat(first)
            case .diffWorkspace: .diff(.with { $0.base = "main" })
            case .sendPrompt(let send): .prompt(.with { $0.promptID = send.promptID; $0.state = .accepted })
            default: nil
            }
        }
        let panel = try #require(host.workShell.view.list as? WorkPanelView)
        let menu = panel.sidebar.newWorkspaceMenu()
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.representedObject as? String == space.projectID }))
        try await a35Until("workspace selected") { app.work.selectedWorkspaceID == space.workspaceID }
        await peer.sendHost(.workspaceUpserted(space))
        if !lateSetup { await peer.sendHost(.terminalUpserted(setup)) }
        var ready = space
        ready.state = .ready
        await peer.sendHost(.workspaceUpserted(ready))
        await peer.sendHost(.workspaceProgressUpserted(.with { $0.workspaceID = space.workspaceID; $0.stage = .building }))
        try await a35Until("first chat subscribed") { await peer.subscribed.contains("session:" + first.chatID) }
        await peer.sendHost(.chatUpserted(first))
        await peer.resetSession(first)
        try await a35Until("first chat ready") { app.chat.state.chat.chatID == first.chatID }
        if lateSetup { await peer.sendHost(.terminalUpserted(setup)) }
        try await a35Until("Setup arrived") { app.selectedTerminalID == setup.terminalID }
        host.rootView.layoutSubtreeIfNeeded()

        let sidebar = DockWorkShell.panelID
        let chat = DockChatHost.panelID(first.chatID)
        let changes = DockReviewHost.panelID(.changes)
        let terminal = DockAppHost.terminalPanelID(setup.terminalID)
        @MainActor func visible(_ id: String) -> DockGroupView? {
            dock.model.group(holding: id).flatMap { dock.groupView($0.id) }
        }
        let side = try #require(visible(sidebar))
        let middle = try #require(visible(chat))
        #expect(dock.placement.groups.count == 2 && visible(changes) == nil && visible(terminal) == nil)
        #expect(dock.model.group(holding: changes) != nil && dock.model.group(holding: terminal) != nil)
        #expect(side.contentRect == side.bounds && middle.contentRect == middle.bounds)
        #expect(side.plusRect.isEmpty && middle.plusRect.isEmpty)
        #expect(app.chat.pane.stageLine.superview == nil && app.chat.pane.progress == nil)
        let editor = try #require(app.chat.pane.composerText)
        #expect(window.firstResponder === editor && editor.accessibilityRole() == .textArea)
        editor.insertText("Explain the project", replacementRange: NSRange(location: 0, length: 0))
        if lateSetup {
            let layout = dock.model
            #expect(dock.toggleGroup(holding: terminal))
            #expect(visible(terminal) != nil && visible(changes) == nil)
            #expect(dock.toggleGroup(holding: changes))
            #expect(visible(changes) != nil && dock.model == layout)
            #expect(editor.string == "Explain the project")
        }
        try #require(press(app.chat.pane, ComposerID.send))
        try await a35Until("conversation and tools") { visible(terminal) != nil && visible(changes) != nil && !app.chat.pane.list.isHidden }
        host.rootView.layoutSubtreeIfNeeded()
        #expect(app.chat.pane.progress?.stage == .building)
        let tools = try #require(visible(changes))
        let shell = try #require(visible(terminal))
        #expect(tools.plusRect.isEmpty && tools.creationMenu().items.isEmpty && side.creationMenu().items.isEmpty)
        #expect(middle.creationMenu().items.map(\.identifier) == [DockPlusID.newChat])
        #expect(shell.creationMenu().items.map(\.identifier) == [DockPlusID.newTerminal])
        let pointer = A905Pointer(window: window)
        let index = try #require(tools.group.tabs.firstIndex(of: changes))
        let close = DockTabArt(tokens: dock.tokens).closeRect(in: tools.tabFrames[index])
        let point = CGPoint(x: close.midX, y: close.midY)
        try pointer.hover(at: point, in: tools)
        tools.viewWillDraw()
        #expect(!tools.tabHints.contains { $0.text == "Close" })
        let layout = dock.model
        try pointer.click(at: point, in: tools)
        try pointer.drag(from: point, to: CGPoint(x: -100, y: 120), in: tools)
        #expect(dock.model == layout)
        let files = DockReviewHost.panelID(.files)
        let file = tools.tabFrames[try #require(tools.group.tabs.firstIndex(of: files))]
        try pointer.click(at: CGPoint(x: file.midX, y: file.midY), in: tools)
        #expect(dock.model.group(holding: changes)?.active == files)
        #expect(await peer.commands.allSatisfy { if case .closeTerminal = $0.body { false } else { true } })
    }
}
