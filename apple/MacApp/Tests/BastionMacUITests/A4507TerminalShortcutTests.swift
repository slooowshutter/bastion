import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private func a4507Workspace(
    _ check: @MainActor (AppModel, DockAppHost, NSWindow, NSTextView, SwiftTermSurface) throws -> Void
) async throws {
    var snapshot = try A949AppBench.snapshot()
    let chat = try #require(snapshot.chats.first)
    let id = BastionID.make()
    snapshot.terminals = [.with {
        $0.workspaceID = chat.workspaceID
        $0.terminalID = id
        $0.title = "zsh"
        $0.state = .running
        $0.cols = 80
        $0.rows = 24
    }]
    let closed = Shared(false)
    try await withFixApp(snapshot: snapshot, answer: { command in
        if case .closeTerminal = command.body { closed.value = true }
        return nil
    }) { app, host in
        let window = try #require(host.window)
        try await a35Until("the workspace terminal") { app.surface(of: id) != nil }
        let saved = AppearanceSettings.current
        AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
        defer { AppearanceSettings.current = saved }
        AppearanceSettings.current.layout = .notion
        window.setContentSize(NSSize(width: 1920, height: 900))
        app.chat.show(chat.chatID, inWorkspace: chat.workspaceID)
        app.work.show(workspaceID: chat.workspaceID, onHost: "rec-box")
        app.select(id)
        host.rootView.layoutSubtreeIfNeeded()
        let surface = try #require(app.surface(of: id))
        let composer = try #require(app.chat.pane.composerText)
        try #require(surface.window === window && composer.window === window)
        try #require(window.makeFirstResponder(composer))
        try check(app, host, window, composer, surface)
        #expect(app.selectedTerminalID == id && app.surface(of: id) === surface)
        #expect(app.host.model.tabs.map(\.id) == [id])
    }
    #expect(!closed.value)
}

@MainActor @Test func a4507_chatHidesAndRestoresTheSameTerminalAndDraft() async throws {
    try await a4507Workspace { app, host, window, composer, surface in
        let button = host.rootView.terminalButton
        let oldHide = try #require(button.onPress)
        #expect(button.toolTip == "Hide the terminal group (⌘J)")
        #expect(button.accessibilityHelp() == button.toolTip)
        composer.string = "Keep this draft"
        composer.didChangeText()
        surface.feed(Data("Retained output".utf8))
        let layout = host.dockView.model
        let sheet = NSView(frame: host.rootView.bounds)
        host.rootView.addSubview(sheet)
        app.toggleTerminal()
        #expect(!button.accessibilityPerformPress())
        #expect(surface.window === window && window.firstResponder === composer)
        sheet.removeFromSuperview()

        app.toggleTerminal()
        #expect(surface.window == nil && window.firstResponder === composer)
        #expect(composer.string == "Keep this draft" && host.dockView.model == layout)
        #expect(button.accessibilityLabel() == "Show the terminal")
        #expect(button.accessibilityHelp() == "Show the terminal group (⌘J)")
        oldHide()
        #expect(surface.window == nil)

        app.toggleTerminal()
        #expect(surface.window === window && window.firstResponder === surface)
        #expect(surface.screenLines().joined().contains("Retained output"))
        app.toggleTerminal()
        #expect(surface.window == nil && window.firstResponder === composer)
        try #require(button.accessibilityPerformPress())
        #expect(surface.window === window && composer.string == "Keep this draft")
    }
}

@MainActor @Test func a4507_classicFocusesTheTerminalAndNotionKeepsASharedGroup() async throws {
    try await a4507Workspace { app, host, window, composer, surface in
        AppearanceSettings.current.layout = .classic
        app.toggleTerminal()
        #expect(window.firstResponder === surface && composer.window === window)

        AppearanceSettings.current.layout = .notion
        let dock = host.dockView
        let conversation = DockChatHost.panelID(try #require(app.chat.shown?.chatID))
        let terminal = DockAppHost.terminalPanelID(try #require(app.selectedTerminalID))
        let group = try #require(dock.model.group(holding: conversation)?.id)
        dock.change {
            $0.move(terminal, to: group, at: 0)
            $0.activate(conversation)
            $0.maximize(group)
        }
        try #require(window.makeFirstResponder(composer))
        try #require(surface.window == nil && dock.placement.groups.count == 1)
        app.toggleTerminal()
        #expect(window.firstResponder === surface && dock.model.group(group)?.active == terminal)
        app.toggleTerminal()
        #expect(window.firstResponder === app.chat.pane.composerText)
        #expect(dock.model.group(group)?.active == conversation && dock.placement.groups.count == 1)
    }
}
