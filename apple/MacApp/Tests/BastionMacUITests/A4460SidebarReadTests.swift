import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4460Sidebar(_ test: @MainActor (AppModel, WorkPanelView, [BNChat]) throws -> Void) async throws {
    let organization = BastionID.make(), project = BastionID.make(), first = BastionID.make(), second = BastionID.make()
    let snapshot = BNHostSnapshot.with { state in
        state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        state.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.name = "Guide"; $0.kind = .git
        }]
        state.workspaces = [first, second].map { id in
            .with {
                $0.workspaceID = id; $0.projectID = project; $0.createdMs = 1; $0.state = .ready
                $0.name = id == first ? "Map" : "Route"
                $0.branch = $0.name
            }
        }
    }
    let chats = [first, first, second].map { space in
        BNChat.with {
            $0.chatID = BastionID.make(); $0.workspaceID = space; $0.createdMs = 2; $0.state = .idle; $0.lastSeq = 7
        }
    }
    try await withFixApp(snapshot: snapshot) { app, dock in
        try await a35Until("the live host and its two workspaces") {
            LiveMachineTarget.resolve("rec-box", in: app) != nil && app.hosts["rec-box"]?.work.workspaces.count == 2
        }
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        app.work.show(workspaceID: first, onHost: "rec-box")
        dock.controller.home.leave()
        if !app.work.isListOpen { app.work.toggleList() }
        dock.window?.setContentSize(NSSize(width: 1060, height: 760))
        dock.rootView.layoutSubtreeIfNeeded()
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        // These positions arrive after selection, before any of the chats has been opened.
        app.hosts["rec-box"]?.work.chats = chats
        try test(app, panel, chats)
        #expect(dock.window?.isVisible != true)
    }
}

@MainActor private func a4460Menu(_ panel: WorkPanelView, _ workspace: String) throws -> NSMenu {
    let id = panel.layoutShown == .notion ? SidebarID.row(workspace) : WorkID.row(workspace)
    let row = try #require(find(panel, id))
    let window = try #require(row.window)
    let event = try #require(NSEvent.mouseEvent(
        with: .rightMouseDown, location: row.convert(CGPoint(x: 8, y: 8), to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    return try #require(row.menu(for: event))
}

@MainActor @Test func a4460_menuMarksOnlyTheSelectedWorkspaceAndDisablesWhenRead() async throws {
    try await a4460Sidebar { app, panel, chats in
        let selected = try #require(app.work.selected)
        let other = try a4460Menu(panel, chats[2].workspaceID)
        #expect(other.item(withTitle: "Mark as read") == nil && app.work.selected == selected)
        let menu = try a4460Menu(panel, chats[0].workspaceID)
        #expect(menu.items.first?.title == "Rename…")
        let item = try #require(menu.item(withTitle: "Mark as read"))
        try #require(item.isEnabled)
        #expect(chats.allSatisfy { app.chat.dot(of: $0, onHost: "rec-box") == .unread })
        menu.performActionForItem(at: menu.index(of: item))
        #expect(chats.map { app.chat.dot(of: $0, onHost: "rec-box") } == [.idle, .idle, .unread])
        #expect(app.work.selected == selected)
        let disabled = try a4460Menu(panel, chats[0].workspaceID)
        #expect(disabled.item(withTitle: "Mark as read")?.isEnabled == false)
    }
}

@MainActor @Test func a4460_newTurnsDuplicatesAndSelectionChangesRetireTheAction() async throws {
    try await a4460Sidebar { app, panel, chats in
        let space = chats[0].workspaceID
        let menu = try a4460Menu(panel, space)
        let item = try #require(menu.item(withTitle: "Mark as read"))
        try #require(item.isEnabled)
        app.hosts["rec-box"]?.work.chats[0].lastSeq += 1
        menu.performActionForItem(at: menu.index(of: item))
        #expect(chats.allSatisfy { app.chat.dot(of: $0, onHost: "rec-box") == .unread })
        app.hosts["rec-box"]?.work.chats = chats
        let stale = try a4460Menu(panel, space)
        let read = try #require(stale.item(withTitle: "Mark as read"))
        try #require(read.isEnabled)
        var duplicate = chats[0]
        duplicate.workspaceID = chats[2].workspaceID
        app.hosts["rec-box"]?.work.chats.append(duplicate)
        let ambiguous = try a4460Menu(panel, space)
        #expect(ambiguous.item(withTitle: "Mark as read")?.isEnabled == false)
        stale.performActionForItem(at: stale.index(of: read))
        app.hosts["rec-box"]?.work.chats = chats
        let moved = try a4460Menu(panel, space)
        let previous = try #require(moved.item(withTitle: "Mark as read"))
        try #require(previous.isEnabled)
        app.work.show(workspaceID: chats[2].workspaceID, onHost: "rec-box")
        if !app.work.isListOpen { app.work.toggleList() }
        moved.performActionForItem(at: moved.index(of: previous))
        #expect(app.work.selected?.workspace.workspaceID == chats[2].workspaceID)
        #expect(chats.allSatisfy { app.chat.dot(of: $0, onHost: "rec-box") == .unread })
    }
}
