import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func a4272Work(_ name: String) -> WorkState {
    var work = WorkState()
    let project = BastionID.make(), workspace = BastionID.make()
    work.projects = [.with { $0.projectID = project; $0.name = "Winter"; $0.kind = .git; $0.createdMs = 1 }]
    work.workspaces = [.with {
        $0.workspaceID = workspace; $0.name = name; $0.state = .ready; $0.projectID = project; $0.createdMs = 2
    }]
    for title in ["Another chat", "Aurora café"] {
        work.chats.append(.with {
            $0.chatID = BastionID.make(); $0.workspaceID = workspace; $0.title = title
            $0.createdMs = 3; $0.state = .idle; $0.agent = "claude"
        })
    }
    return work
}

@MainActor @Test func a4272_anEarlierEpochOnTheSameConnectionCannotOpenTheChat() async throws {
    let source = a4272Work("Valley")
    try await withFixApp { app, dock in
        let host = "rec-box"
        try await a35Until("the original Mac") { app.hosts[host]?.state.epoch != nil }
        app.hosts[host]?.work = source
        let original = try #require(app.hosts[host])
        let owner = dock.controller
        owner.attachDashboard()
        let model = try #require(owner.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        let palette = owner.palette
        defer { palette.close() }
        let shown = app.chat.shown, watches = app.chat.followedChats
        let slots = Set(app.chat.slots.keys)
        palette.open("aurora", animated: false)
        let card = try #require(palette.card)
        let row = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
        try #require(palette.items.first?.glyph == .content(.chat))
        app.hosts[host]?.state.epoch = 2
        #expect(app.hosts[host]?.connection === original.connection)
        #expect(!row.accessibilityPerformPress())
        palette.runSelected()
        #expect(palette.isOpen && app.chat.shown == shown)
        palette.update()
        try #require(palette.items.first?.contentAvailable?() == true)
        model.appRegistered()
        palette.runSelected()
        #expect(palette.isOpen)
        palette.update()
        app.hosts[host]?.welcomeHostID = "another-mac"
        palette.runSelected()
        #expect(palette.isOpen)
        palette.update()
        #expect(!palette.items.contains { $0.glyph == .content(.chat) })
        #expect(app.chat.shown == shown && app.chat.followedChats == watches && Set(app.chat.slots.keys) == slots)
        #expect(owner.window?.isVisible == false && owner.window?.isKeyWindow == false)
        app.hosts[host] = original
    }
}

@MainActor private func a4272Scene(_ run: (FixtureDock, A1802Hosts, String, String, PaletteController) throws -> Void) throws {
    let model = try Fixture.shellModel()
    let scene = FixtureDock(model: model, state: WorkState())
    let hosts = A1802Hosts()
    hosts.chips = Array(model.hosts.prefix(2))
    try #require(hosts.chips.count == 2)
    let home = hosts.chips[0].id, other = hosts.chips[1].id
    let current = a4272Work("Base")
    hosts.works[home] = current
    hosts.works[home]?.chats.removeLast()
    hosts.works[other] = a4272Work("Valley")
    scene.dock.controller.dashboard?.model.isFixture = true
    scene.work.hosts = hosts.commands.hosts
    scene.chat.hosts = hosts.commands.hosts
    scene.review.hosts = hosts.commands.hosts
    scene.work.show(workspaceID: current.workspaces[0].workspaceID, onHost: home)
    let palette = scene.dock.controller.palette
    defer { palette.close() }
    palette.open("aurora", animated: false)
    try #require(palette.items.count == 1 && palette.items.first?.glyph == .content(.chat))
    try run(scene, hosts, home, other, palette)
    #expect(scene.root.window?.isVisible == false && scene.root.window?.isKeyWindow == false)
}

@MainActor @Test func a4272_invalidOrReplacedDestinationsAndHiddenRowsDoNothing() throws {
    try a4272Scene { scene, hosts, home, other, palette in
        let original = try #require(hosts.works[other])
        let card = try #require(palette.card)
        for change: (inout WorkState) -> Void in [
            { $0.projects.removeAll() }, { $0.projects.append(original.projects[0]) }, { $0.projects[0].chief = true },
            { $0.workspaces.append(original.workspaces[0]) }, { $0.workspaces[0].archivedMs = 5 },
            { $0.workspaces[0].state = .moving }, { $0.workspaces[0].movedToHostID = "another-mac" },
            { $0.workspaces[0].moveID = BastionID.make() }, { $0.workspaces[0].movedMs = 5 },
            { $0.chats.append(original.chats[1]) }, { $0.chats.removeFirst() },
        ] {
            var changed = original
            change(&changed)
            hosts.works[other] = changed
            palette.runSelected()
            #expect(palette.isOpen)
            palette.update()
            #expect(!palette.items.contains { $0.glyph == .content(.chat) })
            hosts.works[other] = original
            palette.update()
        }
        let stale = try #require(palette.items.first)
        for change: (inout WorkState) -> Void in [
            { $0.projects[0].createdMs += 1 }, { $0.workspaces[0].createdMs += 1 },
            { $0.chats[1].nativeSessionID = "replacement" }, { $0.chats[1].createdMs += 1 },
            { $0.chats[1].title = "Aurora cafe\u{301}" }, { $0.chats[1].title += " " },
        ] {
            var changed = original
            change(&changed)
            hosts.works[other] = changed
            stale.run()
            #expect(palette.isOpen)
        }
        hosts.works[other] = original
        card.field.isHidden = true
        stale.run()
        #expect(palette.isOpen)
        card.field.isHidden = false
        let cover = NSView(frame: scene.root.bounds)
        scene.root.addSubview(cover)
        stale.run()
        cover.removeFromSuperview()
        #expect(palette.isOpen && scene.work.selected?.hostID == home)
        palette.setText("auror")
        stale.run()
        #expect(palette.isOpen && scene.work.selected?.hostID == home)
        palette.close()
        palette.open("aurora", animated: false)
        palette.runSelected()
        #expect(!palette.isOpen && scene.work.selected?.hostID == other)
        #expect(scene.chat.shown == ShownChat(hostID: other, workspaceID: original.workspaces[0].workspaceID,
                                              chatID: original.chats[1].chatID))
    }
}

/// Restoring the previous responder runs synchronously inside PaletteController.close().
@MainActor private final class A4272Responder: NSView {
    var restored: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        let action = restored
        restored = nil
        action?()
        return true
    }
}

@MainActor @Test func a4272_focusRestorationCannotRedirectTheResult() throws {
    try a4272Scene { scene, hosts, home, other, palette in
        palette.close()
        let window = try #require(scene.root.window)
        let responder = A4272Responder(frame: .zero)
        scene.root.addSubview(responder)
        defer { responder.removeFromSuperview() }
        for changed in [home, other] {
            try #require(window.makeFirstResponder(responder))
            palette.open("aurora", animated: false)
            try #require(palette.items.first?.contentAvailable?() == true)
            responder.restored = { hosts.works[changed]?.workspaces[0].createdMs += 1 }
            palette.runSelected()
            #expect(!palette.isOpen && responder.restored == nil)
            #expect(scene.work.selected?.hostID == home && scene.chat.shown?.hostID == home)
        }
    }
}
