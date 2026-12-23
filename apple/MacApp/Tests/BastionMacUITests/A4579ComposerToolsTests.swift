import AppKit
import BastionKit
import Testing
import os
@testable import BastionMacUI

@MainActor private func a4579Visit(
    _ test: @MainActor (AppModel, DockAppHost, ComposerView, BNChat, () -> [String]) async throws -> Void
) async throws {
    let host = "rec-box", organization = BastionID.make(), project = BastionID.make(), workspace = BastionID.make()
    let chat = BNChat.with {
        $0.chatID = BastionID.make(); $0.workspaceID = workspace; $0.createdMs = 4
        $0.title = "Guide"; $0.agent = "claude"; $0.state = .idle
    }
    let snapshot = BNHostSnapshot.with { snapshot in
        snapshot.organizations = [.with { $0.organizationID = organization; $0.createdMs = 1; $0.name = "Studio" }]
        snapshot.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.createdMs = 2; $0.name = "Alpine"; $0.kind = .git
        }]
        snapshot.workspaces = [.with {
            $0.workspaceID = workspace; $0.projectID = project; $0.createdMs = 3; $0.state = .ready; $0.name = "Trail"
        }]
        snapshot.chats = [chat]
    }
    let reads = OSAllocatedUnfairLock(initialState: [String]())
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .listChatTools(let request) = command.body else { return nil }
        reads.withLock { $0.append(request.chatID) }
        return .chatTools(.with { $0.chatID = request.chatID; $0.builtinKnown = true })
    }) { app, dock in
        dock.controller.feed.attach(app)
        try await a35Until("paired project") {
            LiveMachineTarget.resolve(host, in: app) != nil && app.hosts[host]?.work.chats == [chat]
        }
        dock.window?.setContentSize(NSSize(width: 1440, height: 900))
        app.chat.show(chat.chatID, inWorkspace: workspace)
        app.work.show(workspaceID: workspace, onHost: host)
        dock.controller.home.leave()
        app.render()
        // FixHost answers the host subscription only. Finish the pane's replay here.
        try await a35Until("chat subscription") { app.chat.isBehind(ofChat: chat.chatID, onHost: host) }
        app.chat.receive(.catchingUp(chatID: chat.chatID, false), from: host)
        dock.rootView.layoutSubtreeIfNeeded()
        let slot = try #require(app.chat.frontSlot)
        try #require(slot.chat.chatID == chat.chatID && !dock.shownDrawers.contains(.tools))
        let button = try #require(find(slot.pane.composer, ComposerID.tools) as? NSButton)
        try #require(button.isEnabled && !button.isHiddenOrHasHiddenAncestor && !button.visibleRect.isEmpty)
        try await test(app, dock, slot.pane.composer, chat, { reads.withLock { $0 } })
    }
}

@MainActor @Test func a4579_bothLayoutsOpenTheSameCheckedDrawerWithoutAnEarlyToolRead() async throws {
    try await a4579Visit { app, dock, composer, chat, reads in
        let appearance = AppearanceSettings(defaults: MemoryDefaults())
        composer.appearanceSettings = appearance
        let text = try #require(find(composer, ComposerID.text) as? NSTextView)
        let window = try #require(text.window)
        try #require(window.makeFirstResponder(text))
        text.insertText("Draft", replacementRange: NSRange(location: 0, length: 0))
        for layout in [PageLayout.classic, .notion] {
            appearance.layout = layout
            dock.rootView.layoutSubtreeIfNeeded()
            let button = try #require(find(composer, ComposerID.tools) as? NSButton)
            let attach = try #require(find(composer, ComposerID.attach) as? NSButton)
            #expect(button.image != nil && button.isEnabled && !button.isHidden)
            #expect(button.accessibilityLabel() == "Chat tools")
            #expect(button.toolTip == "Show tools for this chat")
            #expect(attach.frame.maxX < button.frame.minX && attach.frame.size == button.frame.size)
            #expect(text.string == "Draft" && window.firstResponder === text)
            #expect(app.drawerTools == nil && reads().isEmpty)
        }
        try #require(press(composer, ComposerID.tools))
        try await a35Until("verified tool list") { app.toolsDrawerModel() != nil }
        #expect(dock.shownDrawers.contains(.tools) && reads() == [chat.chatID])
        #expect(app.drawerTools?.source.shown == app.chat.shown && text.string == "Draft")
    }
}

@MainActor @Test func a4579_maximizedChatRevealsThePreviouslyClosedToolsTab() async throws {
    try await a4579Visit { app, dock, composer, chat, reads in
        let panel = DockChatHost.panelID(chat.chatID)
        let group = try #require(dock.controller.dock.model.group(holding: panel))
        dock.controller.dock.change { $0.maximize(group.id) }
        dock.rootView.layoutSubtreeIfNeeded()
        #expect(!dock.shownDrawers.contains(.tools) && reads().isEmpty)
        try #require(press(composer, ComposerID.tools))
        try await a35Until("visible tools alongside chat") { app.toolsDrawerModel() != nil }
        #expect(dock.shownDrawers.contains(.tools) && reads() == [chat.chatID])
    }
}

@MainActor @Test func a4579_obsoleteClickNeverChangesDrawerOrReadsAReplacement() async throws {
    try await a4579Visit { app, dock, composer, chat, reads in
        let button = try #require(find(composer, ComposerID.tools) as? NSButton)
        let original = try #require(app.hosts["rec-box"])
        @MainActor func stale(_ edit: (inout AppModel.Host) -> Void) {
            var changed = original
            edit(&changed)
            app.hosts["rec-box"] = changed
            button.performClick(nil)
            #expect(!dock.shownDrawers.contains(.tools) && app.drawerTools == nil)
            app.hosts["rec-box"] = original
        }
        stale { $0.connectionState = .disconnected }
        stale { $0.welcomeHostID = "replacement" }
        stale { $0.toolSnapshotGeneration = nil }
        stale { $0.work.projects[0].createdMs += 1 }
        stale { $0.work.workspaces[0].createdMs += 1 }
        stale { $0.work.chats[0].createdMs += 1 }
        stale { $0.work.projects = [] }
        app.chat.show(chat.chatID, inWorkspace: chat.workspaceID)
        button.performClick(nil)
        #expect(!dock.shownDrawers.contains(.tools))
        app.render()
        dock.rootView.layoutSubtreeIfNeeded()
        let current = try #require(find(composer, ComposerID.tools) as? NSButton)
        #expect(current !== button)
        app.chat.receive(.catchingUp(chatID: chat.chatID, true), from: "rec-box")
        #expect(find(composer, ComposerID.tools) == nil)
        current.performClick(nil)
        app.chat.receive(.catchingUp(chatID: chat.chatID, false), from: "rec-box")
        dock.rootView.layoutSubtreeIfNeeded()
        let renewed = try #require(find(composer, ComposerID.tools) as? NSButton)
        #expect(renewed !== current)
        current.performClick(nil)
        #expect(!dock.shownDrawers.contains(.tools) && reads().isEmpty)
    }
}

@MainActor @Test func a4579_compactChatAndDictationKeepTheirControls() async throws {
    try await a4579Visit { _, _, composer, _, reads in
        let size = composer.frame.size
        composer.setFrameSize(NSSize(width: 180, height: size.height))
        composer.layoutSubtreeIfNeeded()
        let tools = try #require(find(composer, ComposerID.tools) as? NSButton)
        let send = try #require(find(composer, ComposerID.send))
        let text = try #require(find(composer, ComposerID.text) as? NSTextView)
        #expect(!send.isHidden && text.isEditable)
        #expect(tools.isHidden || tools.frame.maxX <= send.frame.minX)
        composer.setFrameSize(size)
        composer.model.dictation = ComposerDictation(startedAt: Date())
        composer.layoutSubtreeIfNeeded()
        #expect(find(composer, ComposerID.tools) == nil && find(composer, ComposerID.dictateDone) != nil)
        composer.model.dictation = nil
        composer.layoutSubtreeIfNeeded()
        #expect(find(composer, ComposerID.tools) != nil && reads().isEmpty)
    }
}
