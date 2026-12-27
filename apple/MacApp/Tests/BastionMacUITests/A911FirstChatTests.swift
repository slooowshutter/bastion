import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A911FirstChatTests {
    private func withNewWorkspace(
        _ check: @MainActor (AppModel, A35Host, DockAppHost, BNWorkspace, BNChat) async throws -> Void
    ) async throws {
        let saved = AppearanceSettings.current
        AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
        AppearanceSettings.current.layout = .notion
        defer { AppearanceSettings.current = saved }
        try await a4530App { app, peer, setting, defaults in
            let ref = setting.scope.ref
            let dock = try #require(app.host as? DockAppHost)
            dock.window?.setContentSize(NSSize(width: 1490, height: 900))
            app.hosts[ref.hostID]?.work.agents = [.with {
                $0.agentID = "claude"; $0.name = "Claude"; $0.kind = .claude; $0.builtIn = true
            }]
            app.chat.chatSettings = ChatSettings(defaults: defaults)
            app.chat.projectDefaultsApp = { [weak app] in app }
            app.chat.setModelList(.with { $0.models = [.with { $0.id = "one"; $0.name = "One" }] },
                                  ofAgent: "claude", onHost: ref.hostID)
            let catalog = try #require(ProjectChatDefaults(ref, app: app))
            catalog.save(model: "claude/one", in: app.chat.chatSettings)
            let space = BNWorkspace.with {
                $0.projectID = ref.projectID; $0.workspaceID = BastionID.make()
                $0.name = "Tirana"; $0.branch = "tirana"; $0.createdMs = 50; $0.state = .creating
            }
            let first = BNChat.with {
                $0.workspaceID = space.workspaceID; $0.chatID = BastionID.make(); $0.createdMs = 60
                $0.agent = "claude"; $0.model = "one"; $0.account = "a"; $0.state = .idle
            }
            await peer.set { command in
                switch command.body {
                case .createWorkspace: .workspace(space)
                case .diffWorkspace: .diff(.with { $0.base = "main" })
                case .createChat: .chat(first)
                case .sendPrompt(let send): .prompt(.with { $0.promptID = send.promptID; $0.state = .accepted })
                default: nil
                }
            }
            app.render()
            dock.rootView.layoutSubtreeIfNeeded()
            let panel = try #require(dock.workShell.view.list as? WorkPanelView)
            let menu = panel.sidebar.newWorkspaceMenu()
            let index = try #require(menu.items.firstIndex { $0.representedObject as? String == ref.projectID })
            menu.performActionForItem(at: index)
            try await a35Until("the sidebar chose the new workspace") { app.work.selectedWorkspaceID == space.workspaceID }
            await peer.sendHost(.workspaceUpserted(space))
            try await a35Until("workspace setup") { app.work.selected?.workspace == space }
            #expect(await peer.commands.allSatisfy { !$0.hasCreateChat && !$0.hasSendPrompt })
            var ready = space
            ready.state = .ready
            try await check(app, peer, dock, ready, first)
        }
    }

    @Test func a911_firstChatOpensOnceWithFocusAndKeepsSetupAvailable() async throws {
        try await withNewWorkspace { app, peer, dock, ready, first in
            let setup = BNTerminalInfo.with {
                $0.workspaceID = ready.workspaceID; $0.terminalID = BastionID.make(); $0.name = "Setup"
                $0.state = .running; $0.createdMs = 55; $0.epoch = 1; $0.cols = 80; $0.rows = 24
            }
            await peer.sendHost(.terminalUpserted(setup))
            try await a35Until("Setup is open") { app.selectedTerminalID == setup.terminalID }
            await peer.hold { $0.hasCreateChat }
            await peer.sendHost(.workspaceUpserted(ready))
            try await a35Until("first chat request") { await peer.heldCount == 1 }
            await peer.sendHost(.workspaceUpserted(ready))
            app.render()
            await peer.sendHost(.chatUpserted(first))
            try await a35Until("new chat visible") { app.chat.shown?.chatID == first.chatID }
            await peer.release()
            try await a35Until("chat watch") { await peer.subscribed.contains("session:" + first.chatID) }
            await peer.resetSession(first)
            try await a35Until("empty transcript") { app.chat.state.chat.chatID == first.chatID && app.chat.pane.list.isHidden }
            dock.rootView.layoutSubtreeIfNeeded()
            let group = try #require(dock.dockView.model.group(holding: DockChatHost.panelID(first.chatID)))
            let terminal = try #require(dock.dockView.model.group(holding: DockAppHost.terminalPanelID(setup.terminalID)))
            #expect(group.id != terminal.id && group.active == DockChatHost.panelID(first.chatID))
            #expect(app.chat.chatsOnScreen == [first.chatID])
            let text = try #require(app.chat.pane.composerText)
            #expect(text.window === dock.window && dock.window?.firstResponder === text)
            #expect(text.isEditable && !text.isHiddenOrHasHiddenAncestor && text.accessibilityRole() == .textArea)
            let commands = await peer.commands
            #expect(commands.filter(\.hasCreateChat).map(\.createChat) == [.with {
                $0.workspaceID = ready.workspaceID; $0.agent = "claude"; $0.model = "one"
            }])
            #expect(commands.filter(\.hasSendPrompt).isEmpty)
            let pane = app.chat.pane
            #expect(abs(pane.composer.frame.midY - pane.bounds.midY) <= 0.5)
            text.insertText("Explain this project", replacementRange: NSRange(location: 0, length: 0))
            try #require(press(app.chat.pane, ComposerID.send))
            try await a35Until("first message") { await peer.commands.contains(where: \.hasSendPrompt) }
            try await a35Until("the transcript replaces the empty state") { !pane.list.isHidden }
            dock.rootView.layoutSubtreeIfNeeded()
            #expect(pane.composer.frame.maxY == pane.bounds.maxY)
            let sent = await peer.commands.filter(\.hasSendPrompt).map(\.sendPrompt)
            #expect(sent.map(\.chatID) == [first.chatID] && sent.first?.blocks.first?.text == "Explain this project")
            app.work.railClick(ready.workspaceID)
            app.work.show(workspaceID: ready.workspaceID, onHost: "studio")
            #expect(app.chat.chatsOnScreen == [first.chatID])
            #expect(await peer.commands.count(where: \.hasCreateChat) == 1)
        }
    }

    @Test func a911_firstChatReplyBeforePublicationSurvivesALateSetupTab() async throws {
        try await withNewWorkspace { app, peer, dock, ready, first in
            await peer.sendHost(.workspaceUpserted(ready))
            try await a35Until("first chat from the reply") { app.chat.shown?.chatID == first.chatID }
            let editor = try #require(app.chat.pane.composerText)
            #expect(dock.window?.firstResponder === editor)
            editor.insertText("Draft", replacementRange: NSRange(location: 0, length: 0))
            await peer.sendHost(.chatUpserted(first))
            let setup = BNTerminalInfo.with {
                $0.workspaceID = ready.workspaceID; $0.terminalID = BastionID.make(); $0.name = "Setup"
                $0.state = .running; $0.createdMs = 55; $0.epoch = 1; $0.cols = 80; $0.rows = 24
            }
            await peer.sendHost(.terminalUpserted(setup))
            try await a35Until("late Setup") { app.selectedTerminalID == setup.terminalID }
            #expect(app.chat.chatsOnScreen == [first.chatID])
            #expect(app.chat.pane.composerText === editor && dock.window?.firstResponder === editor)
            #expect(editor.string == "Draft")
            #expect(await peer.commands.count(where: \.hasCreateChat) == 1)
            #expect(await peer.commands.filter(\.hasSendPrompt).isEmpty)
        }
    }

    @Test func a911_firstChatRefusalLeavesTheWorkspaceOpenAndDoesNotRetry() async throws {
        try await withNewWorkspace { app, peer, _, ready, _ in
            await peer.set { command in
                guard command.hasCreateChat else { return nil }
                return .error(.with { $0.code = .failedPrecondition; $0.message = "Agent unavailable" })
            }
            await peer.sendHost(.workspaceUpserted(ready))
            try await a35Until("chat refusal") { app.lastNotice?.contains("Agent unavailable") == true }
            app.render()
            app.work.show(workspaceID: ready.workspaceID, onHost: "studio")
            #expect(app.work.selected?.workspace == ready && app.chat.shown == nil)
            #expect(await peer.commands.count(where: \.hasCreateChat) == 1)
        }
    }

    @Test(arguments: [false, true])
    func a911_firstChatLeavesManualSetupInFront(approved: Bool) async throws {
        try await withNewWorkspace { app, peer, _, ready, first in
            var project = try #require(app.work.selected?.project)
            project.settings.setupCommand = "make setup"
            project.setupApproved = approved
            await peer.sendHost(.projectUpserted(project))
            await peer.sendHost(.workspaceUpserted(ready))
            try await a35Until("ready with setup") { app.work.selected?.workspace == ready }
            if approved {
                try await a35Until("approved setup allows chat") { app.chat.shown?.chatID == first.chatID }
            } else {
                project.setupApproved = true
                await peer.sendHost(.projectUpserted(project))
                try await a35Until("later approval") { app.work.selected?.project?.setupApproved == true }
                #expect(app.chat.shown == nil)
            }
            #expect(await peer.commands.count(where: \.hasCreateChat) == (approved ? 1 : 0))
            #expect(await peer.commands.allSatisfy { !$0.hasSendPrompt })
        }
    }

    @Test(arguments: ["left", "failed", "archived", "replaced", "existing chat"])
    func a911_firstChatDoesNotRunForAStaleOrOccupiedWorkspace(_ reason: String) async throws {
        try await withNewWorkspace { app, peer, _, ready, first in
            if reason == "left" { app.work.railClick(ready.workspaceID) }
            if reason == "existing chat" { await peer.sendHost(.chatUpserted(first)) }
            var changed = ready
            if reason == "failed" { changed.state = .failed }
            if reason == "archived" { changed.state = .archived }
            if reason == "replaced" { changed.createdMs += 1 }
            await peer.sendHost(.workspaceUpserted(changed))
            try await a35Until("workspace changed") {
                app.hosts["studio"]?.work.workspaces.contains(changed) == true
            }
            await peer.sendHost(.workspaceUpserted(ready))
            app.work.show(workspaceID: ready.workspaceID, onHost: "studio")
            try await a35Until("ready again") { app.work.selected?.workspace == ready }
            app.render()
            #expect(await peer.commands.allSatisfy { !$0.hasCreateChat && !$0.hasSendPrompt })
        }
    }
}

private extension BNCommand {
    var hasCreateChat: Bool { if case .createChat = body { true } else { false } }
    var hasSendPrompt: Bool { if case .sendPrompt = body { true } else { false } }
}
