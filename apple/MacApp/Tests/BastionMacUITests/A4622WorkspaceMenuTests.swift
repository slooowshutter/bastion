import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4622WorkspaceMenuTests {
    private func open(_ app: AppModel, _ workspace: String) throws -> NSMenu {
        let dock = try #require(app.host as? DockAppHost)
        dock.rootView.layoutSubtreeIfNeeded()
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        let id = panel.layoutShown == .notion ? SidebarID.row(workspace) : WorkID.row(workspace)
        let row = try #require(find(panel, id))
        let window = try #require(row.window)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: row.convert(CGPoint(x: 8, y: 8), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try #require(row.menu(for: event))
    }

    private func choose(_ title: String, in menu: NSMenu) throws {
        let item = try #require(menu.item(withTitle: title))
        try #require(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
    }

    private func previews(_ commands: [BNCommand]) -> [String] {
        var ids: [String] = []
        for command in commands {
            switch command.body {
            case .previewArchive(let target): ids.append(target.workspaceID)
            case .archiveWorkspace, .openTerminal, .closeTerminal, .runWorkspaceCommand:
                Issue.record("A row menu must never directly archive, open or close a terminal or run a command.")
            default: break
            }
        }
        return ids
    }

    @Test func a4622_mountedDetailsKeepRenameAndPinAndOmitUnverifiedFacts() async throws {
        try await a4530App(withChat: true) { app, peer, _, _ in
            let dock = try #require(app.host as? DockAppHost)
            dock.controller.feed.attach(app)
            let selected = try #require(app.work.selected)
            let host = selected.hostID, id = selected.workspace.workspaceID
            app.hosts[host]?.work.supportsWorkspacePins = true
            var git = BNGitState.with {
                $0.branch = selected.workspace.branch
                $0.linesAdded = 4100
                $0.linesRemoved = 0
                $0.pullRequest.state = .open
                $0.pullRequest.number = 23
                $0.pullRequest.url = "https://github.com/studio/alpine/pull/23"
            }
            app.review.receive(.state(workspaceID: id, git), from: host)
            let menu = try open(app, id)
            #expect(menu.items.first?.title == "Rename…")
            #expect(menu.item(withTitle: "Pin") != nil)
            #expect(menu.item(withTitle: "Mark as read") != nil)
            #expect(menu.item(withTitle: "Show terminal") == nil)
            let title = try #require(menu.item(withTitle: "Studio Mac · Guide · feature"))
            #expect(!title.isEnabled && title.action == nil)
            let facts = try #require(menu.item(withTitle: "1 chat · +4.1k · −0 · PR #23"))
            #expect(!facts.isEnabled && facts.action == nil)
            #expect(facts.accessibilityLabel() == "1 chat, 4100 lines added, 0 lines removed, Pull request 23")

            git.pullRequest.number = 24
            git.clearLinesAdded()
            app.review.receive(.state(workspaceID: id, git), from: host)
            let partial = try open(app, id)
            #expect(partial.item(withTitle: "1 chat · −0") != nil)
            git.branch = "another"
            app.review.receive(.state(workspaceID: id, git), from: host)
            let wrong = try open(app, id)
            #expect(wrong.item(withTitle: "1 chat") != nil)
            var chat = try #require(app.hosts[host]?.work.chats.first)
            chat.workspaceID = BastionID.make()
            app.hosts[host]?.work.chats.append(chat)
            let ambiguous = try open(app, id)
            #expect(!ambiguous.items.contains(where: { $0.title.contains("chat") }))
            #expect(app.work.selected == selected)
            let commands = await peer.commands
            #expect(previews(commands).isEmpty)
        }
    }

    @Test func a4622_archiveRequiresTheSameMenuAndOnlyOpensTheOrdinaryPreview() async throws {
        try await a4530App { app, peer, _, _ in
            let selected = try #require(app.work.selected)
            let host = selected.hostID, id = selected.workspace.workspaceID
            let snapshot = try #require(app.hosts[host])
            let other = try #require(snapshot.work.workspaces.first { $0.workspaceID != id })
            let index = try #require(snapshot.work.workspaces.firstIndex { $0.workspaceID == id })
            let stale = try open(app, id)
            let inactive = try open(app, other.workspaceID)
            #expect(inactive.item(withTitle: "Archive…") == nil && inactive.item(withTitle: "Show terminal") == nil)
            try choose("Archive…", in: stale)
            for change: (inout AppModel.Host) -> Void in [
                { $0.state.epoch = 2 },
                { $0.welcomeHostID = BastionID.make() },
                { $0.work.workspaces[index].branch += "-changed" },
                { $0.work.workspaces[index].moveID = BastionID.make() },
                { $0.work.workspaces[index].state = .archiving; $0.work.workspaces[index].error.message = "Paused" },
                { $0.work.projects[0].createdMs += 1 },
                { $0.work.projects[0].kind = .folder }
            ] {
                let old = try open(app, id)
                var replacement = snapshot
                change(&replacement)
                app.hosts[host] = replacement
                try choose("Archive…", in: old)
                #expect(app.archive.sheet == nil)
                app.hosts[host] = snapshot
            }

            let covered = try open(app, id)
            let dock = try #require(app.host as? DockAppHost)
            dock.setSheet(NSView(frame: .zero))
            try choose("Archive…", in: covered)
            dock.setSheet(nil)
            let moved = try open(app, id)
            app.work.show(workspaceID: other.workspaceID, onHost: host)
            app.work.show(workspaceID: id, onHost: host)
            if !app.work.isListOpen { app.work.toggleList() }
            try choose("Archive…", in: moved)
            #expect(app.archive.sheet == nil)
            await peer.set { command in
                if case .previewArchive = command.body { return .archivePreview(BNArchivePreview()) }
                return nil
            }
            let fresh = try open(app, id)
            try choose("Archive…", in: fresh)
            try choose("Archive…", in: fresh)
            try await a35Until("archive plan from the selected workspace") { app.archive.sheet?.plan != nil }
            app.archive.send(ArchiveSheetAction.cancel)
            #expect(app.archive.sheet == nil && app.work.selected == selected)
            let commands = await peer.commands
            #expect(previews(commands) == [id])
        }
    }

    @Test func a4622_revealOnlyTheOriginalTerminalWithoutCreatingOrClosingOne() async throws {
        try await a4530App(withChat: true) { app, peer, _, _ in
            let selected = try #require(app.work.selected)
            let host = selected.hostID, workspace = selected.workspace.workspaceID
            let dock = try #require(app.host as? DockAppHost)
            let window = try #require(dock.window)
            window.setContentSize(NSSize(width: 1920, height: 900))
            let id = BastionID.make()
            let terminal = BNTerminalInfo.with {
                $0.terminalID = id; $0.workspaceID = workspace
                $0.state = .running; $0.cols = 80; $0.rows = 24; $0.epoch = 1; $0.createdMs = 4
            }
            await peer.sendHost(.terminalUpserted(terminal))
            try await a35Until("existing terminal tab") { app.selectedTerminalID == id && app.surface(of: id) != nil }
            let panel = DockAppHost.terminalPanelID(id)
            let surface = try #require(app.surface(of: id))
            dock.rootView.layoutSubtreeIfNeeded()
            dock.dockView.setGroup(holding: panel, visible: false)
            try #require(surface.window == nil)
            let old = try open(app, workspace)
            app.hosts[host]?.state.terminals[0].workspaceID = BastionID.make()
            try choose("Show terminal", in: old)
            let wrong = try open(app, workspace)
            #expect(wrong.item(withTitle: "Show terminal") == nil && surface.window == nil)
            app.hosts[host]?.state.terminals[0].workspaceID = workspace
            let fresh = try open(app, workspace)
            try choose("Show terminal", in: fresh)
            try await a35Until("the selected terminal receives focus") { surface.window === window && window.firstResponder === surface }
            #expect(app.work.selected == selected && app.surface(of: id) === surface)
            let commands = await peer.commands
            #expect(previews(commands).isEmpty)
        }
    }
}
